import Foundation

/// The red count on a dock icon, from the label macOS shows on the same app in its own Dock.
public enum DockBadge {
    /// The text to show, or nil for no badge. Counts over 99 read "99+"; other labels, such as "!", stay as they are.
    public static func text(_ label: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, label != "0" else {
            return nil
        }
        if let count = Int(label) { return count > 99 ? "99+" : String(count) }
        return String(label.prefix(4))
    }
}

/// Recently used files, grouped by the app that opens them, for each dock icon's right-click menu.
public enum RecentDocuments {
    public struct File: Equatable, Sendable {
        public let url: URL
        public let lastUsed: Date
        /// The app that opens the file.
        public let appBundleID: String?

        public init(url: URL, lastUsed: Date, appBundleID: String?) {
            self.url = url
            self.lastUsed = lastUsed
            self.appBundleID = appBundleID
        }
    }

    /// Whether a file belongs in the list: no apps, nothing hidden and nothing inside ~/Library except the
    /// iCloud Drive and cloud storage folders that live there.
    public static func isWorthShowing(_ url: URL, home: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let library = home.standardizedFileURL.appending(path: "Library").path + "/"
        if path.hasPrefix(library),
           !["Mobile Documents/", "CloudStorage/"].contains(where: { path.hasPrefix(library + $0) }) { return false }
        if url.pathExtension.lowercased() == "app" { return false }
        return !url.pathComponents.contains { $0.hasPrefix(".") && $0 != "." && $0 != ".." }
    }

    /// The newest files for each app, at most `perApp` each, newest first.
    public static func byApp(_ files: [File], perApp: Int = 6) -> [String: [URL]] {
        var result: [String: [URL]] = [:]
        for file in files.sorted(by: { $0.lastUsed > $1.lastUsed }) {
            guard let app = file.appBundleID else { continue }
            var list = result[app, default: []]
            guard list.count < perApp, !list.contains(file.url) else { continue }
            list.append(file.url)
            result[app] = list
        }
        return result
    }
}

/// The newest items in a dock folder, shown as a list when the folder is clicked.
public enum FolderStack {
    public struct Item: Equatable, Sendable {
        public let url: URL
        /// When the item arrived in the folder, or when it last changed if that is unknown.
        public let date: Date?
        public let isHidden: Bool

        public init(url: URL, date: Date?, isHidden: Bool) {
            self.url = url
            self.date = date
            self.isHidden = isHidden
        }
    }

    /// Visible items, newest first, at most `limit`. Items with no date go last, by name.
    public static func newest(_ items: [Item], limit: Int = 15) -> [URL] {
        items.filter { !$0.isHidden && !$0.url.lastPathComponent.hasPrefix(".") }
            .sorted { lhs, rhs in
                switch (lhs.date, rhs.date) {
                case let (left?, right?) where left != right: left > right
                case (_?, nil): true
                case (nil, _?): false
                default: lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
                }
            }
            .prefix(limit)
            .map(\.url)
    }
}

/// Teaching mode: a clean screen for sharing, with only the lesson apps left showing.
public enum TeachingMode {
    /// Video calls, the LMS and the whiteboard stay visible while teaching.
    public static let lessonApps: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.cisco.webexmeetingsapp", "Cisco-Systems.Spark",
        "com.google.Chrome.app.glehcgipolpjgbnbphkpddlooebplenl",   // A Worthy Learning Platform
        "com.google.Chrome.app.bjegdhmhbocbmieaadifinpcfmapepil",   // A Worthy Whiteboard
    ]

    /// Whether an app stays visible while teaching.
    public static func keepsVisible(_ bundleID: String?, own: String) -> Bool {
        guard let bundleID else { return false }
        return bundleID == own || lessonApps.contains(bundleID)
    }

    /// The running apps to hide, in the order given, leaving out apps already hidden and the lesson apps.
    public static func appsToHide(running: [(bundleID: String, hidden: Bool)], own: String) -> [String] {
        var seen = Set<String>()
        return running.compactMap { app in
            guard !app.hidden, !keepsVisible(app.bundleID, own: own), seen.insert(app.bundleID).inserted else { return nil }
            return app.bundleID
        }
    }
}
