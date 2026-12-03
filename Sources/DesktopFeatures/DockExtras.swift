import AppKit
import ApplicationServices
import DesktopCore

/// Reads the unread counts macOS shows on apps in its own Dock, which keeps running behind the A-Worthy
/// dock. Needs Accessibility permission; without it there are simply no badges.
@MainActor
enum DockBadgeReader {
    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows the macOS prompt that leads to Privacy & Security > Accessibility.
    static func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Badge text by app bundle identifier.
    static func badges() -> [String: String] {
        guard isAllowed,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return [:] }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var result: [String: String] = [:]
        for list in children(of: app) where string(list, kAXRoleAttribute) == kAXListRole {
            for item in children(of: list) where string(item, kAXSubroleAttribute) == "AXApplicationDockItem" {
                guard let text = DockBadge.text(string(item, "AXStatusLabel")),
                      let url = value(item, kAXURLAttribute) as? URL,
                      let id = Bundle(url: url)?.bundleIdentifier else { continue }
                result[id] = text
            }
        }
        return result
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AnyObject] ?? []).map { $0 as! AXUIElement }
    }
}

/// Files used in the last month, grouped by the app that opens them, from the Spotlight index.
@MainActor
final class RecentDocumentsIndex {
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    private let onUpdate: ([String: [URL]]) -> Void

    init(onUpdate: @escaping ([String: [URL]]) -> Void) {
        self.onUpdate = onUpdate
    }

    func refresh() {
        guard query == nil else { return }
        let month = Date().addingTimeInterval(-30 * 86_400)
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "%K >= %@", NSMetadataItemLastUsedDateKey, month as NSDate)
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.collect() }
        }
        self.query = query
        if !query.start() { finish() }
    }

    func stop() { finish() }

    private func collect() {
        guard let query else { return }
        query.stop()
        let home = URL.homeDirectory
        var files: [RecentDocuments.File] = []
        var apps: [String: String?] = [:]   // file extension to app, so each type is looked up once
        for index in 0..<min(query.resultCount, 400) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  let used = item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date else { continue }
            let url = URL(fileURLWithPath: path)
            guard RecentDocuments.isWorthShowing(url, home: home), !path.contains(".app/") else { continue }
            let type = url.pathExtension.lowercased()
            guard !type.isEmpty else { continue }   // folders and extensionless files
            if apps[type] == nil {
                apps[type] = NSWorkspace.shared.urlForApplication(toOpen: url).flatMap { Bundle(url: $0)?.bundleIdentifier }
            }
            files.append(.init(url: url, lastUsed: used, appBundleID: apps[type] ?? nil))
        }
        finish()
        onUpdate(RecentDocuments.byApp(files))
    }

    private func finish() {
        query?.stop()
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        query = nil
    }
}

/// The list that opens when a dock folder is clicked: its newest items, as the macOS Dock's stacks do.
@MainActor
enum FolderStackMenu {
    static func show(_ folder: URL) {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        let items = contents.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return FolderStack.Item(url: url, date: values?.addedToDirectoryDate ?? values?.contentModificationDate,
                                    isHidden: values?.isHidden ?? false)
        }
        let menu = NSMenu()
        let newest = FolderStack.newest(items)
        if newest.isEmpty {
            menu.addItem(withTitle: "Nothing here yet", action: nil, keyEquivalent: "").isEnabled = false
        }
        for url in newest {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(Target.open(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = url
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 22, height: 22)
            item.image = icon
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let finder = NSMenuItem(title: "Open in Finder", action: #selector(Target.open(_:)), keyEquivalent: "")
        finder.target = Target.shared
        finder.representedObject = folder
        menu.addItem(finder)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        @objc func open(_ sender: NSMenuItem) {
            (sender.representedObject as? URL).map { _ = NSWorkspace.shared.open($0) }
        }
    }
}

/// The teaching mode button's artwork: a mortarboard on a rounded tile, lit while teaching.
@MainActor
enum TeachingIcon {
    static func image(on: Bool, accent: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 18, dy: 18), xRadius: 52, yRadius: 52)
            (on ? accent : NSColor(red: 0.13, green: 0.17, blue: 0.27, alpha: 1)).setFill()
            tile.fill()
            let config = NSImage.SymbolConfiguration(pointSize: 120, weight: .bold)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: "graduationcap.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let size = symbol.size
                symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 + 22,
                                       width: size.width, height: size.height))
            }
            return true
        }
    }
}
