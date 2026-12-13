import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.ps
import UniformTypeIdentifiers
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
            let url = URL(fileURLWithPath: path, isDirectory: false)
            guard RecentDocuments.isWorthShowing(url, home: home), !path.contains(".app/") else { continue }
            let type = url.pathExtension.lowercased()
            guard !type.isEmpty else { continue }   // folders and extensionless files
            if apps[type] == nil {
                // The cache is per extension. Asking for a specific file's handler
                // can block the Dock on a protected or offline folder during startup.
                let app = UTType(filenameExtension: type)
                    .flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
                    .flatMap { Bundle(url: $0)?.bundleIdentifier }
                apps[type] = .some(app)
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
        FolderStackPopup.show(newest(), footer: ("Open Screenshots Folder", folder), empty: "No screenshots yet")
    }

    static func takeScreenshot() {
        let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

/// Resolve the source before asynchronous file loading. A later drag may replace the pasteboard.
@MainActor
enum DockFileDrop {
    case app(isBin: Bool, perform: ([URL]) -> Void)
    case folder(URL, inboxOnly: Bool = false)

    func handler(for providers: [NSItemProvider], pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> (([URL]) -> Void)? {
        let inbox = providers.contains { $0.registeredTypeIdentifiers.contains(InboxDrag.marker.rawValue) }
            || pasteboard.types?.contains(InboxDrag.marker) == true
        switch self {
        case .app(let isBin, let perform):
            return inbox && isBin ? nil : perform
        case .folder(let folder, let inboxOnly):
            guard inbox || !inboxOnly else { return nil }
            return { FolderDropper.drop($0, into: folder, copyOnly: inbox) }
        }
    }
}

/// Shitbox drags always copy. Other sources keep the existing same-disk move behaviour.
@MainActor
enum FolderDropper {
    static func drop(_ urls: [URL], into folder: URL, copyOnly: Bool) {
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
                if action == .move && !copyOnly {
                    try manager.moveItem(at: url, to: target)
                } else {
                    try manager.copyItem(at: url, to: target)
                }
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
