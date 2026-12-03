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
    /// The LMS and the whiteboard stay visible while teaching; everything else, video calls included, is hidden.
    public static let lessonApps: Set<String> = [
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

/// The lesson timer on the teaching mode tile: time taught, or time left when a lesson length is set.
public enum LessonTimer {
    public enum Phase: Equatable, Sendable {
        case running
        /// Five minutes or less to go.
        case endingSoon
        /// Past the set length.
        case over
    }

    /// Lesson lengths offered, in minutes.
    public static let lengths = [30, 45, 60, 90, 120]
    public static let warning: TimeInterval = 5 * 60

    /// The caption: elapsed time with no length set, otherwise time left, then "+" time over.
    public static func caption(elapsed: TimeInterval, length: TimeInterval?) -> (text: String, phase: Phase) {
        let elapsed = max(0, elapsed)
        guard let length, length > 0 else { return (clock(Int(elapsed)), .running) }
        let left = length - elapsed
        if left > 0 {
            // Rounded up, so "0:00" shows only once the lesson is over.
            return (clock(Int(left.rounded(.up))), left <= warning ? .endingSoon : .running)
        }
        return ("+" + clock(Int(-left)), .over)
    }

    /// Seconds until the end-of-lesson chime, or nil with no length set or once the lesson is over.
    public static func chimeDelay(elapsed: TimeInterval, length: TimeInterval?) -> TimeInterval? {
        guard let length, length > 0, elapsed < length else { return nil }
        return length - max(0, elapsed)
    }

    /// "4:07" under an hour, "1h05" from an hour.
    public static func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        if seconds >= 3600 { return String(format: "%dh%02d", seconds / 3600, seconds % 3600 / 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Files dropped on a dock folder, handled as Finder does: moved on the same disk, copied to another one.
public enum FolderDrop {
    public enum Action: Equatable, Sendable { case move, copy, skip }

    /// Skips items already in the folder and the folder itself or any folder that contains it.
    public static func action(for item: URL, into folder: URL, sameVolume: Bool) -> Action {
        let item = item.standardizedFileURL.path, folder = folder.standardizedFileURL.path
        let parent = (item as NSString).deletingLastPathComponent
        if parent == folder || folder == item || folder.hasPrefix(item + "/") { return .skip }
        return sameVolume ? .move : .copy
    }
}

/// The screenshots dock stack: the newest captures from the screenshot folder, its month folders and the desktop.
public enum ScreenCaptures {
    /// Whether a file is a capture, by the flag macOS sets on screenshots or by its name.
    public static func isCapture(name: String, flagged: Bool) -> Bool {
        !name.hasPrefix(".") && (flagged || DesktopTidy.isCapture(name))
    }
}

/// The lesson log: one spreadsheet row per lesson taught, for records and invoicing.
public enum LessonLog {
    public static let header = "Date,Start,End,Minutes,Student,Folder"

    /// A CSV row. Times are local; minutes are rounded to the nearest whole minute.
    public static func row(start: Date, end: Date, student: String?, folder: String?,
                           calendar: Calendar = .current) -> String {
        func two(_ value: Int) -> String { String(format: "%02d", value) }
        let s = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
        let e = calendar.dateComponents([.hour, .minute], from: end)
        let minutes = Int((max(0, end.timeIntervalSince(start)) / 60).rounded())
        return ["\(s.year ?? 0)-\(two(s.month ?? 0))-\(two(s.day ?? 0))",
                "\(two(s.hour ?? 0)):\(two(s.minute ?? 0))", "\(two(e.hour ?? 0)):\(two(e.minute ?? 0))",
                String(minutes), field(student ?? ""), field(folder ?? "")].joined(separator: ",")
    }

    /// Quotes a field holding a comma, quote or line break, doubling quotes inside it.
    public static func field(_ text: String) -> String {
        guard text.contains(where: { ",\"\n\r".contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
