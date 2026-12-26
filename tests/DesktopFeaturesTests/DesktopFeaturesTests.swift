import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import DesktopCore
@testable import DesktopFeatures

@MainActor
@Test func launcherAndCompanionRestoreThePersistedOriginal() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let sprite = try makeSprite(at: directory)
    let app = try makeApplication(in: directory, id: "com.example.sample", name: "Sample")
    let controller = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)

    try controller.addApplications([app, app])
    let entry = try #require(controller.applications.first)
    #expect(controller.applications.count == 1)
    let launchURL = try #require(entry.applicationURL())
    let originalIdentity = try #require(LauncherEntry.fileIdentity(app))
    #expect(LauncherEntry.fileIdentity(launchURL) == originalIdentity)
    controller.setThemeIcon(sprite)
    controller.useThemeIcon(for: entry)
    controller.toggleFavorite(entry)
    controller.setMenuBarVisible(true)
    controller.setTopBarVisible(true)
    #expect(!controller.fitWindowsBelowTopBar)
    controller.setFitWindowsBelowTopBar(true)
    controller.setMascotVisible(true)
    controller.setMascotCorner(.topLeft)
    controller.launch(entry)
    #expect(controller.lastError != nil)

    let reopened = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)
    #expect(reopened.menuBarVisible)
    #expect(reopened.topBarVisible)
    #expect(reopened.fitWindowsBelowTopBar)
    #expect(reopened.mascotVisible)
    #expect(reopened.mascotCorner == .topLeft)
    #expect(reopened.applications.first?.favorite == true)
    #expect(reopened.applications.first?.icon != nil)

    try reopened.restoreOriginals()
    let restored = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)
    #expect(!restored.menuBarVisible)
    #expect(!restored.topBarVisible)
    #expect(!restored.fitWindowsBelowTopBar)
    #expect(!restored.mascotVisible)
    #expect(restored.mascotCorner == .bottomRight)
    #expect(restored.applications.isEmpty)
}

@MainActor
@Test func turningOnSeveralFeaturesKeepsTheRestAndRestores() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)

    controller.setDockVisible(true)
    controller.turnOn(dock: false, topBar: true, lessons: false)
    #expect(controller.dockVisible)
    #expect(controller.topBarVisible)
    #expect(!controller.agendaVisible)

    controller.turnOn(dock: true, topBar: true, lessons: true)
    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(reopened.dockVisible && reopened.topBarVisible && reopened.agendaVisible && reopened.lessonNudges)
    #expect(!reopened.autoModes)

    try reopened.restoreOriginals()
    #expect(!reopened.dockVisible && !reopened.topBarVisible && !reopened.agendaVisible && !reopened.lessonNudges)
}

@MainActor
@Test func companionStickerSurvivesReopeningAndRestoresTheDefault() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let art = try makeSprite(at: directory)
    let stickerURLs = ["sticker-reading": art, "sticker-cheer": art]
    let oldPreferences: [String: Any] = [
        "menuBarVisible": false,
        "mascotVisible": false,
        "mascotCorner": "bottomRight",
        "applications": [],
    ]
    try JSONSerialization.data(withJSONObject: [
        "version": 1, "original": oldPreferences, "current": oldPreferences,
    ]).write(to: file)
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true, stickerURLs: stickerURLs)

    #expect(controller.lastError == nil)
    #expect(!controller.topBarVisible)
    #expect(controller.availableMascotStickers == [.reading, .cheer])
    #expect(controller.mascotSticker == .reading)
    #expect(controller.mascotPreviewImage != nil)
    controller.setMascotSticker(.cheer)
    #expect(controller.mascotSticker == .cheer)
    controller.setStickerURLs(["sticker-reading": art])
    #expect(controller.mascotSticker == .reading)
    controller.setStickerURLs(stickerURLs)
    #expect(controller.mascotSticker == .cheer)

    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true, stickerURLs: stickerURLs)
    #expect(reopened.mascotSticker == .cheer)
    try reopened.restoreOriginals()
    #expect(reopened.mascotSticker == .reading)
    #expect(!reopened.hasChangesToRestore)
}

@MainActor
@Test func invalidApplicationBatchPreservesEarlierLauncherState() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let original = try makeApplication(in: directory, id: "com.example.first", name: "First")
    let candidate = try makeApplication(in: directory, id: "com.example.second", name: "Second")
    let invalid = directory.appending(path: "missing.app")
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)

    try controller.addApplications([original])
    #expect(throws: (any Error).self) { try controller.addApplications([candidate, invalid]) }
    #expect(controller.applications.map(\.name) == ["First"])
    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(reopened.applications.map(\.name) == ["First"])
}

@MainActor
@Test func unreadableSettingsRemainAvailableForRecovery() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let invalid = Data("unreadable settings".utf8)
    try invalid.write(to: file)

    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(controller.lastError != nil)
    controller.setMenuBarVisible(true)
    #expect(!controller.menuBarVisible)
    #expect(throws: (any Error).self) { try controller.restoreOriginals() }
    #expect(try Data(contentsOf: file) == invalid)
}

private func makeTestDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "AWorthyDesktopFeatures-\(UUID().uuidString)", directoryHint: .isDirectory)
        .standardizedFileURL
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func makeApplication(in directory: URL, id: String, name: String, info: [String: Any] = [:]) throws -> URL {
    let app = directory.appending(path: "\(name).app", directoryHint: .isDirectory)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    var plist: [String: Any] = [
        "CFBundleIdentifier": id,
        "CFBundlePackageType": "APPL",
        "CFBundleDisplayName": name,
    ]
    plist.merge(info) { _, new in new }
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appending(path: "Info.plist"))
    return app
}

private func makeSprite(at directory: URL) throws -> URL {
    let file = directory.appending(path: "sprite.png")
    let context = try #require(CGContext(
        data: nil, width: 1536, height: 2288, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    let pixels = try #require(context.makeImage())
    let image = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(image, pixels, nil)
    try #require(CGImageDestinationFinalize(image))
    return file
}

@MainActor
@Test func shortcutsModesAndEverydaySettingsPersistAndRestore() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let folder = directory.appending(path: "To mark", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let document = directory.appending(path: "Syllabus.pdf")
    try Data("%PDF".utf8).write(to: document)
    let first = try makeApplication(in: directory, id: "com.example.first", name: "First")
    let second = try makeApplication(in: directory, id: "com.example.second", name: "Second")
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)

    try controller.addApplications([first, second])
    try controller.addShortcut(at: folder, kind: .folder)
    try controller.addShortcut(at: folder, kind: .folder)
    try controller.addShortcut(at: document, kind: .document)
    try controller.addWebsite(name: "LMS", address: "lms.example.org")
    #expect(controller.shortcuts.map(\.name) == ["To mark", "Syllabus.pdf", "LMS"])
    #expect(throws: ShortcutError.notAFolder) { try controller.addShortcut(at: document, kind: .folder) }
    #expect(throws: ShortcutError.notADocument) { try controller.addShortcut(at: folder, kind: .document) }

    // Saving a mode records favourites; activating another mode replaces them.
    let marking = try #require(controller.modes.first { $0.name == "Marking" })
    let teaching = try #require(controller.modes.first { $0.name == "Teaching" })
    var requested: [ModeAppearance] = []
    controller.onModeAppearance = { requested.append($0) }
    controller.activateMode(marking.id)
    let firstEntry = try #require(controller.applications.first { $0.name == "First" })
    controller.toggleFavorite(firstEntry)
    controller.setShortcut(controller.shortcuts[2], visible: false, inMode: marking.id)
    controller.updateMode(marking.id)
    controller.activateMode(teaching.id)
    #expect(controller.applications.allSatisfy { !$0.favorite })
    #expect(controller.visibleShortcuts.count == 3)
    controller.activateMode(marking.id)
    #expect(controller.applications.filter(\.favorite).map(\.name) == ["First"])
    #expect(controller.visibleShortcuts.map(\.name) == ["To mark", "Syllabus.pdf"])
    #expect(requested == [.light, .light, .light])

    // Hiding the last visible shortcut is refused because an empty list means "show all".
    controller.setShortcut(controller.shortcuts[0], visible: false, inMode: marking.id)
    controller.setShortcut(controller.shortcuts[1], visible: false, inMode: marking.id)
    #expect(controller.lastError != nil)
    #expect(controller.visibleShortcuts.count == 1)

    controller.setLauncherHotkey(.optionSpace)
    controller.setLaunchAtLogin(true)
    controller.setAgendaVisible(true)

    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(reopened.launcherHotkey == .optionSpace)
    #expect(reopened.launchAtLogin)
    #expect(reopened.agendaVisible)
    #expect(reopened.activeMode?.id == marking.id)
    #expect(reopened.shortcuts.count == 3)

    try reopened.restoreOriginals()
    let restored = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(restored.launcherHotkey == nil)
    #expect(!restored.launchAtLogin)
    #expect(!restored.agendaVisible)
    #expect(restored.activeMode == nil)
    #expect(restored.shortcuts.isEmpty)
    #expect(restored.modes == WorkMode.defaults)
}

@MainActor
@Test func preferencesSavedBeforeVersionZeroPointTwoStillLoad() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let preferences: [String: Any] = [
        "menuBarVisible": true, "mascotVisible": false, "mascotCorner": "bottomRight", "applications": [],
    ]
    let stored: [String: Any] = ["version": 1, "original": preferences, "current": preferences]
    try JSONSerialization.data(withJSONObject: stored).write(to: file)

    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(controller.lastError == nil)
    #expect(controller.menuBarVisible)
    #expect(controller.launcherHotkey == nil && !controller.launchAtLogin && !controller.agendaVisible)
    #expect(controller.shortcuts.isEmpty && controller.modes == WorkMode.defaults)
}

@MainActor
@Test func shortcutsAddedAfterSavingAModeStayVisible() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "features.json"), demoMode: true)
    try controller.addWebsite(name: "LMS", address: "lms.example.org")
    try controller.addWebsite(name: "Drive", address: "drive.google.com")
    let marking = try #require(controller.modes.first { $0.name == "Marking" })
    let teaching = try #require(controller.modes.first { $0.name == "Teaching" })

    // Saving with every shortcut visible keeps the mode on "show all".
    controller.activateMode(teaching.id)
    controller.updateMode(teaching.id)
    #expect(controller.activeMode?.shortcuts.isEmpty == true)

    // A mode with an explicit list still shows shortcuts added later.
    controller.activateMode(marking.id)
    controller.setShortcut(controller.shortcuts[1], visible: false, inMode: marking.id)
    try controller.addWebsite(name: "Mark scheme", address: "schemes.example.org")
    #expect(controller.visibleShortcuts.map(\.name) == ["LMS", "Mark scheme"])
    controller.activateMode(teaching.id)
    #expect(controller.visibleShortcuts.count == 3)
}

@MainActor
@Test func desktopLogoFollowsThemeArtworkAndRestoresOff() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let art = try makeSprite(at: directory)
    let controller = DesktopFeaturesController(storageURL: file, spriteURL: art, demoMode: true)
    #expect(!controller.watermarkVisible)
    #expect(!controller.watermarkAvailable)

    controller.setBrandArtwork(mark: art, watermark: art)
    #expect(controller.watermarkAvailable)
    controller.setBrandArtwork(mark: nil, watermark: directory.appending(path: "missing.png"))
    #expect(!controller.watermarkAvailable)

    controller.setWatermarkVisible(true)
    let reopened = DesktopFeaturesController(storageURL: file, spriteURL: art, demoMode: true)
    #expect(reopened.watermarkVisible)
    try reopened.restoreOriginals()
    #expect(!DesktopFeaturesController(storageURL: file, spriteURL: art, demoMode: true).watermarkVisible)
}

@Test func desktopLogoSitsInTheLeftColumnAndFitsTheDisplay() {
    let wide = WatermarkPresentation.logoFrame(for: NSSize(width: 931, height: 232),
                                               in: NSRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(wide.width == 210)
    #expect(wide.minX > 0 && wide.maxX < 250)
    #expect(abs(wide.midX - 125) <= 1 && abs(wide.midY - 300) <= 1)

    // A tall logo is limited by height so it never covers most of the screen.
    let tall = WatermarkPresentation.logoFrame(for: NSSize(width: 100, height: 800),
                                               in: NSRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(tall.height == 240)
    #expect(abs(tall.midX - 125) <= 1)

    #expect(WatermarkPresentation.logoFrame(for: .zero, in: NSRect(x: 0, y: 0, width: 10, height: 10)) == .zero)
}

@MainActor
@Test func calendarSwitchesWorkModesOnlyWhenTheScheduleChanges() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let lesson = AgendaEvent(title: "Ava AMath", start: start, end: start + 3600)
    let marking = AgendaEvent(title: "Marking prelims", start: start + 3600, end: start + 7200)

    controller.evaluateLessons(events: [lesson], at: start + 60)
    #expect(controller.activeMode == nil)   // off until turned on

    controller.setAutoModes(true)
    controller.evaluateLessons(events: [lesson, marking], at: start + 60)
    #expect(controller.activeMode?.name == "Teaching")

    // A mode picked by hand holds while the schedule stays the same.
    let personal = try #require(controller.modes.first { $0.name == "Personal" })
    controller.activateMode(personal.id)
    controller.evaluateLessons(events: [lesson, marking], at: start + 120)
    #expect(controller.activeMode?.name == "Personal")

    controller.evaluateLessons(events: [lesson, marking], at: start + 3700)
    #expect(controller.activeMode?.name == "Marking")
    controller.evaluateLessons(events: [lesson, marking], at: start + 7300)
    #expect(controller.activeMode?.name == "Personal")

    let reopened = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    #expect(reopened.autoModes)
    try reopened.restoreOriginals()
    #expect(!DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true).autoModes)
}

@MainActor
@Test func lessonsAreNudgedOnceAndMatchedToStudentFolders() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let students = directory.appending(path: "02 Students", directoryHint: .isDirectory)
    for name in ["Ava", "Mia Lee", ".hidden"] {
        try FileManager.default.createDirectory(at: students.appending(path: name), withIntermediateDirectories: true)
    }
    try Data().write(to: students.appending(path: "invoice.pdf"))
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    #expect(controller.studentFoldersRoot == nil)   // demo mode never falls back to iCloud Drive
    controller.setStudentFoldersRoot(students)
    #expect(Set(controller.studentFolders.keys) == ["Ava", "Mia Lee"])

    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let lesson = AgendaEvent(title: "Lesson: mia lee English", start: start, end: start + 3600)
    #expect(controller.folder(for: lesson)?.lastPathComponent == "Mia Lee")
    #expect(controller.folder(for: AgendaEvent(title: "Staff meeting", start: start, end: start)) == nil)

    #expect(controller.evaluateLessons(events: [lesson], at: start - 120).isEmpty)   // nudges off
    controller.setLessonNudges(true)
    #expect(controller.evaluateLessons(events: [lesson], at: start - 120) == [lesson])
    #expect(controller.evaluateLessons(events: [lesson], at: start - 60).isEmpty)
}

@MainActor
@Test func topBarQuickAppsListOnlyInstalledAppsInOrder() throws {
    let names = QuickApps.catalogue.map(\.name)
    #expect(names == ["Telegram", "WhatsApp", "Whiteboard", "LMS", "Adventure", "Lure Master"])
    let installed = QuickApps.installed.map(\.name)
    #expect(installed == names.filter(installed.contains))   // catalogue order is kept
    #expect(QuickApps.installed.contains { $0.name == "LMS" })   // the LMS app, or its website

    // A Chrome web app is found by name when its bundle identifier is unknown.
    let folder = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder.appending(path: "Chrome Apps.localized/Sample Board.app"),
                                            withIntermediateDirectories: true)
    #expect(QuickApps.applicationURL(bundleIDs: ["com.example.missing"], chromeAppNames: ["Sample Board"],
                                     applicationsFolder: folder)?.lastPathComponent == "Sample Board.app")
    #expect(QuickApps.applicationURL(bundleIDs: [], chromeAppNames: ["Nope"], applicationsFolder: folder) == nil)

    // An installed web app opens as the app; without it, the fallback website opens instead.
    let target = QuickApps.Target.application(bundleIDs: ["com.example.missing"], chromeAppNames: ["Sample Board"],
                                              fallback: "https://lms.example.com")
    let app = try #require(QuickApps.resolve("LMS", target, applicationsFolder: folder))
    #expect(!app.isWebsite && app.url.lastPathComponent == "Sample Board.app")
    let empty = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: empty) }
    let site = try #require(QuickApps.resolve("LMS", target, applicationsFolder: empty))
    #expect(site.isWebsite && site.url.host == "lms.example.com")
    #expect(QuickApps.resolve("Gone", .application(bundleIDs: [], chromeAppNames: ["Nope"]), applicationsFolder: empty) == nil)
}

@MainActor
@Test func adventureUsesTheSameSafariAppForTopBarAndSavedLauncherTiles() throws {
    let folder = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let chrome = try makeApplication(in: folder.appending(path: "Chrome Apps.localized"),
                                     id: "com.google.Chrome.app.bkjpalbohhapmgbcjilbjhnkmejojdam",
                                     name: "A-Worthy Adventure")
    let old = LauncherEntry(id: UUID(), name: "Adventure", path: chrome.path,
                            bundleID: try #require(LauncherEntry.applicationIdentifier(chrome)),
                            bookmark: try chrome.bookmarkData(options: [.minimalBookmark]))
    let fallback = try #require(old.applicationURL(applicationsFolder: folder))
    let chromeIdentity = try #require(LauncherEntry.fileIdentity(chrome))
    #expect(LauncherEntry.fileIdentity(fallback) == chromeIdentity)
    let safariID = "com.apple.Safari.WebApp.\(UUID())"
    let safari = try makeApplication(in: folder, id: safariID, name: "A-Worthy Adventure", info: [
        "CFBundlePackageType": "AAPL",
        "LSTemplateApplicationParameters": ["CFBundleIdentifier": "com.apple.Safari.WebApp"],
        "Manifest": ["start_url": "https://adventure.a-worthy.com/"]
    ])
    let item = try #require(QuickApps.catalogue.first { $0.name == "Adventure" })
    let app = try #require(QuickApps.resolve(item.name, item.target, applicationsFolder: folder))
    #expect(!app.isWebsite && app.url.path == safari.path)
    #expect(LauncherEntry.applicationIdentifier(safari) == safariID)
    #expect(old.applicationURL(applicationsFolder: folder)?.path == safari.path)
    try FileManager.default.removeItem(at: chrome)
    #expect(old.applicationURL(applicationsFolder: folder)?.path == safari.path)
}

@Test func adventureRejectsUnrelatedAppsWithTheSameName() throws {
    let folder = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    _ = try makeApplication(in: folder, id: "com.apple.Safari.WebApp.\(UUID())", name: "A-Worthy Adventure", info: [
        "LSTemplateApplicationParameters": ["CFBundleIdentifier": "com.apple.Safari.WebApp"],
        "Manifest": ["start_url": "https://adventure.a-worthy.com.example.org/"]
    ])
    #expect(AdventureWebApp.safariURL(in: folder) == nil)
    let other = try makeApplication(in: folder, id: "com.example.unrelated", name: "Other",
                                    info: ["CFBundlePackageType": "AAPL"])
    #expect(LauncherEntry.applicationIdentifier(other) == nil)
}

@MainActor
@Test func aworthyDockSettingIsRemembered() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let controller = DesktopFeaturesController(storageURL: file, spriteURL: try makeSprite(at: directory), demoMode: true)
    #expect(!controller.dockVisible)
    controller.setDockVisible(true)
    #expect(controller.dockVisible)
    let reopened = DesktopFeaturesController(storageURL: file, spriteURL: try makeSprite(at: directory), demoMode: true)
    #expect(reopened.dockVisible)
    reopened.setDockVisible(false)
    #expect(!reopened.dockVisible)
}

@MainActor
@Test func educationMarkLoadsBeforeTheManagerAndSizesTheMenuIconIndependently() throws {
    let root = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let assets = root.appending(path: "Theme/assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let fallback = EducationMark.load(from: root)
    #expect(fallback.size.height > fallback.size.width)
    #expect(fallback.isValid)

    let url = try makeSprite(at: root)
    try FileManager.default.copyItem(at: url, to: assets.appending(path: "logo-mark.png"))
    let logo = EducationMark.load(from: root)
    let original = try #require(NSImage(contentsOf: url))
    let menu = EducationMark.statusIcon(for: logo)
    #expect(logo.size == original.size)
    #expect(menu.isTemplate)
    #expect(abs(menu.size.height - 19) < 0.001)
    #expect(abs(menu.size.width / menu.size.height - original.size.width / original.size.height) < 0.001)
    #expect(EducationMark.statusIcon(for: nil).isTemplate)
}
