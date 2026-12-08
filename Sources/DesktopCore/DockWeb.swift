import Foundation

/// A web page pinned to the dock as its own tile, such as the LMS or a shared document.
public struct WebPin: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let url: URL
    public let title: String
    public var id: URL { url }

    public init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    /// What the user typed or pasted, as a web address: `https://` is added when no scheme is given,
    /// and only web addresses with a real host are accepted.
    public static func address(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            guard !text.contains("://") else { return nil }
            text = "https://" + text
        }
        guard let url = URL(string: text), let host = url.host(), host.contains(".") || host == "localhost",
              !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return url
    }

    /// The tile's short caption: the site's name from its address, such as "Canvas" for
    /// canvas.school.edu or "Docs" for docs.google.com.
    public static func caption(for url: URL) -> String {
        var labels = (url.host() ?? "").split(separator: ".").map(String.init)
        if labels.first == "www" { labels.removeFirst() }
        guard let first = labels.first, !first.isEmpty else { return "Web" }
        return first.prefix(1).uppercased() + first.dropFirst()
    }

    /// Where a site's icon usually is, best first.
    public static func iconAddresses(for url: URL) -> [URL] {
        guard let scheme = url.scheme, let host = url.host() else { return [] }
        let root = scheme + "://" + host + (url.port.map { ":\($0)" } ?? "")
        return ["/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/favicon.ico"].compactMap { URL(string: root + $0) }
    }

    /// The icon named in a page's HTML, by `<link rel="apple-touch-icon">` or `<link rel="icon">`,
    /// resolved against the page's address. The touch icon is preferred as it is larger.
    public static func iconLink(inHTML html: String, page: URL) -> URL? {
        let pattern = #"<link\b[^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        var touch: URL?, icon: URL?
        for match in regex.matches(in: html, range: range) {
            guard let tagRange = Range(match.range, in: html) else { continue }
            let tag = String(html[tagRange])
            guard let rel = attribute("rel", in: tag)?.lowercased(), let href = attribute("href", in: tag),
                  let resolved = URL(string: href, relativeTo: page)?.absoluteURL else { continue }
            if rel.contains("apple-touch-icon") { touch = touch ?? resolved }
            else if rel.split(separator: " ").contains("icon") { icon = icon ?? resolved }
        }
        return touch ?? icon
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for group in 2...4 {
            if let range = Range(match.range(at: group), in: tag) { return String(tag[range]) }
        }
        return nil
    }
}

/// The new-download count on the Downloads tile.
public enum DownloadsBadge {
    /// Files a browser is still writing; they are not counted until they finish.
    public static func isUnfinished(_ url: URL) -> Bool {
        ["download", "crdownload", "part", "partial"].contains(url.pathExtension.lowercased())
    }

    /// Visible, finished items that arrived after the list was last opened. Nothing counts as new
    /// before the list has been opened once, so the first count is not the whole folder.
    public static func newCount(_ items: [FolderStack.Item], since seen: Date?) -> Int {
        guard let seen else { return 0 }
        return items.filter { item in
            !item.isHidden && !item.url.lastPathComponent.hasPrefix(".") && !isUnfinished(item.url)
                && (item.date.map { $0 > seen } ?? false)
        }.count
    }

    /// The badge text: up to 99, then "99+".
    public static func text(_ count: Int) -> String? {
        count <= 0 ? nil : count > 99 ? "99+" : "\(count)"
    }
}

/// Which files in a dock pop-up get a picture on hover. Folders, apps and downloads still in
/// progress are skipped: their pictures are just icons, or the file is still changing.
public enum FilePreviewRule {
    /// How long the pointer must rest on a row before a picture is made.
    public static let hoverDelay: Duration = .milliseconds(300)
    /// The longest side of the picture, in points.
    public static let side: Double = 300

    public static func shouldPreview(_ url: URL, isFolder: Bool) -> Bool {
        guard url.isFileURL, !isFolder else { return false }
        let ext = url.pathExtension.lowercased()
        if ["app", "pkg", "dmg", "zip", "alias"].contains(ext) { return false }
        return !DownloadsBadge.isUnfinished(url) && !url.lastPathComponent.hasPrefix(".")
    }
}
