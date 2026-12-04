import DesktopCore
import Foundation
import Testing

private func pinned(_ name: String, target: String?, action: String? = nil) -> DockLayout.PinnedApp {
    DockLayout.PinnedApp(pin: .init(url: URL(fileURLWithPath: "/Shortcuts/\(name).app"), name: name, kind: .application),
                         targetBundleID: target, action: action)
}

private func running(_ id: String) -> DockLayout.Running {
    DockLayout.Running(bundleID: id, name: id, url: nil)
}

@Test func shortcutsStandInForTheAppsTheyOpen() {
    let pins = [pinned("A-Worthy Google Chrome", target: "com.google.Chrome"),
                pinned("A-Worthy Mail", target: "com.apple.mail"),
                pinned("A-Worthy Bin", target: nil, action: "open-trash")]
    let layout = DockLayout.entries(pinned: pins,
                                    running: [running("com.google.Chrome"), running("com.apple.calculator"),
                                              running("sg.aworthy.desktop"), running("com.apple.calculator")],
                                    hidden: ["sg.aworthy.desktop"])
    // Chrome is running: its A-Worthy shortcut gets the dot and no second Chrome icon appears.
    #expect(layout.pinned == [.pinned(pins[0], running: true), .pinned(pins[1], running: false),
                              .pinned(pins[2], running: false)])
    #expect(layout.extras == [.running(running("com.apple.calculator"))])
}

@Test func dockTilesAreReadFromTheDockPreferences() {
    let tiles: [[String: Any]] = [
        ["tile-data": ["file-label": "A-Worthy Finder",
                       "file-data": ["_CFURLString": "file:///Shortcuts/A-Worthy%20Finder.app/"]]],
        ["tile-data": ["file-label": "Downloads", "file-data": ["_CFURLString": "file:///Users/me/Downloads/"]]],
        ["tile-type": "spacer-tile", "tile-data": [:]],
        ["tile-data": ["file-data": ["_CFURLString": "https://example.com"]]],
    ]
    let pins = DockLayout.pins(fromDockTiles: tiles, kind: .application)
    #expect(pins.map(\.name) == ["A-Worthy Finder", "Downloads"])
    #expect(pins.first?.url.path == "/Shortcuts/A-Worthy Finder.app")
}

@Test func labelsDropTheShortcutPrefix() {
    #expect(DockLayout.label(for: "A-Worthy Google Chrome") == "Chrome")
    #expect(DockLayout.label(for: "A-Worthy System Settings") == "Settings")
    #expect(DockLayout.label(for: "A-Worthy Desktop") == "A-Worthy")
    #expect(DockLayout.label(for: "A-Worthy Adventure") == "Adventure")
    #expect(DockLayout.label(for: "Calculator") == "Calculator")
}

@Test func appsCanBeAddedToAndRemovedFromTheDock() {
    let tiles: [[String: Any]] = [
        ["tile-data": ["file-label": "A-Worthy Mail", "file-data": ["_CFURLString": "file:///S/Mail.app/"]]],
        ["tile-data": ["file-label": "A-Worthy Bin", "file-data": ["_CFURLString": "file:///S/Bin.app/"]]],
    ]
    let added = DockLayout.adding(URL(fileURLWithPath: "/Applications/Lure Master.app"), name: "Lure Master",
                                  bundleID: "com.example.lure", to: tiles)
    #expect(DockLayout.pins(fromDockTiles: added, kind: .application).map(\.name) == ["A-Worthy Mail", "Lure Master", "A-Worthy Bin"])
    // Adding it again changes nothing.
    let again = DockLayout.adding(URL(fileURLWithPath: "/Applications/Lure Master.app"), name: "Lure Master",
                                  bundleID: nil, to: added)
    #expect(again.count == 3)
    // Without a Bin it goes at the end.
    let noBin = DockLayout.adding(URL(fileURLWithPath: "/A/X.app"), name: "X", bundleID: nil, to: [tiles[0]])
    #expect(DockLayout.pins(fromDockTiles: noBin, kind: .application).map(\.name) == ["A-Worthy Mail", "X"])
    let removed = DockLayout.removing(URL(fileURLWithPath: "/S/Mail.app"), from: added)
    #expect(DockLayout.pins(fromDockTiles: removed, kind: .application).map(\.name) == ["Lure Master", "A-Worthy Bin"])
}

@Test func everyDockIconGetsAShortCaption() {
    #expect(DockLayout.label(for: "A Worthy Learning Platform") == "LMS")
    #expect(DockLayout.label(for: "A-Worthy's Lure Master") == "Lure Master")
    #expect(DockLayout.label(for: "System Settings") == "Settings")
    #expect(DockLayout.hasBuiltInCaption(bundleID: "sg.aworthy.desktop.shortcut.chrome"))
    #expect(DockLayout.hasBuiltInCaption(bundleID: "sg.aworthy.desktop"))
    #expect(!DockLayout.hasBuiltInCaption(bundleID: "com.google.Chrome.app.jphfepaklgbnlpandijbcmcmpbleiann"))
    #expect(!DockLayout.hasBuiltInCaption(bundleID: nil))
}

private func app(_ name: String) -> DockLayout.Entry {
    .pinned(pinned(name, target: "test." + name), running: false)
}

@Test func stacksFoldRelatedAppsWhereTheFirstStood() {
    let entries = ["Finder", "Mail", "Calendar", "A-Worthy WhatsApp", "Claude", "ChatGPT", "Terminal"].map(app)
    let groups = DockLayout.grouped(entries)
    #expect(groups.map(\.id) == ["pin:/Shortcuts/Finder.app", "stack:Chat", "stack:Tools",
                                  "pin:/Shortcuts/Claude.app", "pin:/Shortcuts/ChatGPT.app"])
    #expect(groups[1] == .stack(name: "Chat", members: [app("Mail"), app("A-Worthy WhatsApp")]))
    #expect(groups[2] == .stack(name: "Tools", members: [app("Calendar"), app("Terminal")]))
}

@Test func aLoneStackMemberStaysAPlainTile() {
    let groups = DockLayout.grouped(["Finder", "Terminal", "Mail"].map(app))
    #expect(groups == ["Finder", "Terminal", "Mail"].map { .single(app($0)) })
}
