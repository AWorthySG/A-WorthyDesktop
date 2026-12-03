import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.ps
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
/// Holding Option turns each item into "Copy", for pasting into the whiteboard or the LMS.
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
        show(FolderStack.newest(items), footer: ("Open in Finder", folder))
    }

    static func show(_ urls: [URL], footer: (title: String, url: URL), empty: String = "Nothing here yet") {
        let menu = NSMenu()
        if urls.isEmpty {
            menu.addItem(withTitle: empty, action: nil, keyEquivalent: "").isEnabled = false
        }
        for url in urls {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 22, height: 22)
            let open = NSMenuItem(title: url.lastPathComponent, action: #selector(Target.open(_:)), keyEquivalent: "")
            let copy = NSMenuItem(title: "Copy " + url.lastPathComponent, action: #selector(Target.copy(_:)), keyEquivalent: "")
            copy.keyEquivalentModifierMask = .option
            copy.isAlternate = true
            for item in [open, copy] {
                item.target = Target.shared
                item.representedObject = url
                item.image = icon
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let finder = NSMenuItem(title: footer.title, action: #selector(Target.open(_:)), keyEquivalent: "")
        finder.target = Target.shared
        finder.representedObject = footer.url
        menu.addItem(finder)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()
        @objc func open(_ sender: NSMenuItem) {
            (sender.representedObject as? URL).map { _ = NSWorkspace.shared.open($0) }
        }

        /// Puts the file on the clipboard, with the picture itself for images, so browser apps can paste it.
        @objc func copy(_ sender: NSMenuItem) {
            guard let url = sender.representedObject as? URL else { return }
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            if let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
        }
    }
}

/// The screenshots stack: the newest captures from where macOS saves screenshots, its month folders
/// (where "Tidy desktop" files them) and the desktop.
@MainActor
enum ScreenshotStack {
    /// Where macOS saves screenshots: the Screenshot app's chosen location, or the desktop.
    static var folder: URL {
        let saved = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
            .map { ($0 as NSString).expandingTildeInPath }
        if let saved, FileManager.default.fileExists(atPath: saved) { return URL(fileURLWithPath: saved, isDirectory: true) }
        return URL.desktopDirectory
    }

    static func newest(limit: Int = 15) -> [URL] {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.creationDateKey, .isRegularFileKey, .isDirectoryKey, .isHiddenKey]
        func contents(_ folder: URL) -> [URL] {
            (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        }
        let top = contents(folder)
        // The three newest month folders, such as "2026-12", are enough for the newest captures.
        let months = top.filter { (try? $0.resourceValues(forKeys: keys))?.isDirectory == true }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(3)
        var files = top + months.flatMap(contents)
        if folder.standardizedFileURL != URL.desktopDirectory.standardizedFileURL { files += contents(URL.desktopDirectory) }
        let items: [FolderStack.Item] = files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  ScreenCaptures.isCapture(name: url.lastPathComponent, flagged: isFlagged(url)) else { return nil }
            return FolderStack.Item(url: url, date: values.creationDate, isHidden: values.isHidden ?? false)
        }
        return FolderStack.newest(items, limit: limit)
    }

    /// macOS marks its screenshots with this extended attribute, whatever their name.
    private static func isFlagged(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
    }

    static func show() {
        FolderStackMenu.show(newest(), footer: ("Open Screenshots Folder", folder), empty: "No screenshots yet")
    }

    static func takeScreenshot() {
        let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

/// Files dropped on a dock folder: moved there on the same disk, copied from another, as Finder does.
@MainActor
enum FolderDropper {
    static func drop(_ urls: [URL], into folder: URL) {
        let manager = FileManager.default
        let folderVolume = try? folder.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        var taken = Set((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
        var failed = false
        for url in urls {
            let volume = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
            let same = volume != nil && volume == folderVolume
            let action = FolderDrop.action(for: url, into: folder, sameVolume: same)
            guard action != .skip else { continue }
            let name = DesktopTidy.uniqueName(url.lastPathComponent, taken: taken)
            let target = folder.appending(path: name)
            do {
                if action == .move { try manager.moveItem(at: url, to: target) } else { try manager.copyItem(at: url, to: target) }
                taken.insert(name)
            } catch {
                failed = true
            }
        }
        if failed { NSSound.beep() }
    }
}

/// The internal battery's charge, read the same way as the top bar's battery.
enum PowerSource {
    static func battery() -> (percent: Int?, charging: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Double,
                  let maximum = info[kIOPSMaxCapacityKey] as? Double,
                  maximum > 0, maximum.isFinite, current.isFinite else { continue }
            let charging = info[kIOPSIsChargingKey] as? Bool ?? false
                || info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            return (Int(min(100, max(0, (current / maximum * 100).rounded()))), charging)
        }
        return (nil, false)
    }
}

/// The teaching mode shortcut, Control-Option-T.
enum TeachingShortcut {
    static let label = "⌃⌥T"
    static let keyCode = UInt32(kVK_ANSI_T)
    static let modifiers = UInt32(controlKey | optionKey)
}
