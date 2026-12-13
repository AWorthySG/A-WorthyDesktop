import AppKit
import DesktopCore
import SwiftUI

/// The web pages pinned to the dock, kept in A-Worthy's own settings.
@MainActor
enum WebPinStore {
    private static let key = "DockWebPins"

    static func load() -> [WebPin] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WebPin].self, from: data)) ?? []
    }

    static func save(_ pins: [WebPin]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: key)
    }

    /// Asks for a web address, filled in from the clipboard when it holds one.
    static func ask() -> WebPin? {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "lms.school.edu or https://…"
        if let copied = NSPasteboard.general.string(forType: .string), let url = WebPin.address(copied) {
            field.stringValue = url.absoluteString
        }
        let alert = NSAlert()
        alert.messageText = "Add Web Page to Dock"
        alert.informativeText = "Type or paste the page's address. Clicking its tile opens it in your browser."
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, let url = WebPin.address(field.stringValue) else { return nil }
        return WebPin(url: url, title: WebPin.caption(for: url))
    }

    /// The page showing in the browser's front window.
    static func currentPage(of bundleID: String) -> WebPin? {
        guard let script = BrowserWindows.currentPageScript(bundleID), let output = AppWindows.run(script) else { return nil }
        let parts = output.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first, let url = WebPin.address(first) else { return nil }
        let title = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        return WebPin(url: url, title: title.isEmpty ? WebPin.caption(for: url) : title)
    }
}

/// Each pinned site's icon, fetched once from the site itself (with no cookies) and kept on disk.
@MainActor
enum WebIcons {
    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "A-Worthy Desktop/WebIcons", directoryHint: .isDirectory)
    }

    private static func file(_ url: URL) -> URL {
        folder.appending(path: (url.host() ?? "site") + ".png")
    }

    /// The saved icon, or nil if it has not been fetched yet.
    static func saved(_ url: URL) -> NSImage? {
        NSImage(contentsOf: file(url))
    }

    /// Fetches the site's icon and saves it as a dock tile picture, then calls back on the main actor.
    static func fetch(_ url: URL, done: @escaping @MainActor (NSImage) -> Void) {
        Task { @MainActor in
            guard let icon = await download(url) else { return }
            let tile = tilePicture(icon)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let tiff = tile.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: file(url))
            }
            done(tile)
        }
    }

    nonisolated private static func download(_ url: URL) async -> NSImage? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        func image(at address: URL) async -> NSImage? {
            guard let (data, response) = try? await session.data(from: address),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = NSImage(data: data), image.size.width >= 16 else { return nil }
            return image
        }
        let addresses = WebPin.iconAddresses(for: url)
        if let touch = addresses.first, let found = await image(at: touch) { return found }
        if let (data, _) = try? await session.data(from: url), let html = String(data: data, encoding: .utf8),
           let link = WebPin.iconLink(inHTML: html, page: url), let found = await image(at: link) {
            return found
        }
        for address in addresses.dropFirst() {
            if let found = await image(at: address) { return found }
        }
        return nil
    }

    /// The site's icon centred on a white rounded square, so small favicons still read as dock tiles.
    static func tilePicture(_ icon: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            let card = rect.insetBy(dx: 18, dy: 18)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: card, xRadius: 48, yRadius: 48).fill()
            NSColor(white: 0, alpha: 0.12).setStroke()
            let outline = NSBezierPath(roundedRect: card.insetBy(dx: 1, dy: 1), xRadius: 47, yRadius: 47)
            outline.lineWidth = 2
            outline.stroke()
            let side = card.width * 0.62
            icon.draw(in: NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
            return true
        }
    }

    /// Until the icon arrives: a globe and the site's first letter.
    static func placeholder(_ url: URL) -> NSImage {
        let letter = String(WebPin.caption(for: url).prefix(1))
        return NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            let card = rect.insetBy(dx: 18, dy: 18)
            NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.85, alpha: 1).setFill()
            NSBezierPath(roundedRect: card, xRadius: 48, yRadius: 48).fill()
            let text = NSAttributedString(string: letter, attributes: [
                .font: NSFont.systemFont(ofSize: 120, weight: .heavy), .foregroundColor: NSColor.white])
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
    }
}

/// The Downloads folder and how many files have arrived since its list was last opened.
enum DownloadsWatch {
    static let folder = URL.downloadsDirectory
    private static let seenKey = "DockDownloadsSeen"

    /// Starts counting from now the first time, so the whole folder is not "new".
    @MainActor static func begin() {
        if UserDefaults.standard.object(forKey: seenKey) == nil { markSeen() }
    }

    @MainActor static func markSeen() {
        UserDefaults.standard.set(Date(), forKey: seenKey)
    }

    static func newCount() -> Int {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        let items = contents.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return FolderStack.Item(url: url, date: values?.addedToDirectoryDate ?? values?.creationDate,
                                    isHidden: values?.isHidden ?? false)
        }
        return DownloadsBadge.newCount(items, since: UserDefaults.standard.object(forKey: seenKey) as? Date)
    }

    static func isDownloads(_ url: URL) -> Bool {
        if url.standardizedFileURL.path == folder.standardizedFileURL.path { return true }
        return url.standardizedFileURL.resolvingSymlinksInPath().path == folder.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

/// A tile hopping while its app opens, as the macOS Dock's icons bounce.
struct LaunchBounce: ViewModifier {
    let active: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 4.2
            content.offset(y: active ? -abs(sin(phase)) * height : 0)
        }
    }
}
