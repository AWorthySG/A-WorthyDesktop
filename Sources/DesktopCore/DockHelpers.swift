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

/// What clicking Finder in the dock lists: its open windows, then the usual places.
public enum FinderStack {
    public static let bundleID = "com.apple.finder"

    /// The apps whose dock tile lists their open windows when clicked, instead of just opening.
    public static let windowListingApps: Set<String> = [bundleID, "com.apple.Safari", "com.google.Chrome"]

    /// Finder's titled windows, by their position in Finder's window list. The desktop is an untitled
    /// window, so it is left out.
    public static func listedWindows(_ titles: [String?]) -> [(index: Int, title: String)] {
        titles.enumerated().compactMap { index, title in
            guard let title, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return (index, title)
        }
    }

    /// The places listed under the windows, as Finder's sidebar starts.
    public static func places(home: URL) -> [URL] {
        [home.appending(path: "Desktop"), home.appending(path: "Documents"), home.appending(path: "Downloads"),
         home, URL(filePath: "/Applications")]
    }
}

/// Safari's and Chrome's windows on every desktop, read through each browser's own scripting, since
/// Accessibility only sees the current desktop. macOS asks once before A-Worthy may script each browser.
public enum BrowserWindows {
    /// The window property that is true while the window sits minimised in the Dock.
    static func minimisedProperty(_ bundleID: String) -> String? {
        switch bundleID {
        case "com.apple.Safari": "miniaturized"
        case "com.google.Chrome": "minimized"
        default: nil
        }
    }

    /// Lists each shown or minimised window as `id<TAB>title` lines, front to back.
    public static func listScript(_ bundleID: String) -> String? {
        guard let minimised = minimisedProperty(bundleID) else { return nil }
        return """
        tell application id "\(bundleID)"
            set out to ""
            repeat with w in windows
                try
                    if (visible of w) or (\(minimised) of w) then set out to out & (id of w) & tab & (name of w) & linefeed
                end try
            end repeat
            return out
        end tell
        """
    }

    /// Brings one window forward; macOS then switches to the desktop it is on.
    public static func raiseScript(_ bundleID: String, windowID: Int) -> String? {
        guard let minimised = minimisedProperty(bundleID) else { return nil }
        return """
        tell application id "\(bundleID)"
            set w to window id \(windowID)
            try
                set \(minimised) of w to false
            end try
            set index of w to 1
            activate
        end tell
        """
    }

    /// The windows named in `listScript`'s output; untitled ones are left out.
    public static func parse(_ output: String) -> [(id: Int, title: String)] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let id = Int(parts[0]) else { return nil }
            let title = parts[1].trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : (id, title)
        }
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

    /// Where the stack's pop-up goes: centred over the pointer and just above it, kept whole on screen.
    public static func popupOrigin(pointer: CGPoint, size: CGSize, within screen: CGRect, gap: CGFloat = 12) -> CGPoint {
        let x = min(max(pointer.x - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        let y = min(max(pointer.y + gap, screen.minY + 8), screen.maxY - size.height - 8)
        return CGPoint(x: x, y: y)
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

/// When a calendar lesson begins, the Teach tile offers to start teaching mode.
public enum TeachingPrompt {
    /// The lesson to offer for: a timed, non-marking event starting within `lead` or under way for at most
    /// `window`, that the user has not waved away. Earliest first.
    public static func offer(events: [AgendaEvent], now: Date, dismissed: Set<String>,
                             lead: TimeInterval = 2 * 60, window: TimeInterval = 15 * 60) -> AgendaEvent? {
        events.filter { event in
            !event.allDay && event.end > now && !dismissed.contains(event.occurrenceKey)
                && event.start.timeIntervalSince(now) <= lead && now.timeIntervalSince(event.start) <= window
                && event.title.range(of: "marking", options: [.caseInsensitive, .diacriticInsensitive]) == nil
        }
        .min { $0.start < $1.start }
    }
}

/// A low battery warning on the Teach tile when a lesson is near.
public enum BatteryNudge {
    public static let threshold = 30

    /// Under the threshold, not charging, with a timed lesson under way or starting within `lead`.
    public static func warns(percent: Int?, charging: Bool, events: [AgendaEvent], now: Date,
                             lead: TimeInterval = 30 * 60) -> Bool {
        guard let percent, percent < threshold, !charging else { return false }
        return events.contains { !$0.allDay && $0.end > now && $0.start.timeIntervalSince(now) <= lead }
    }
}

public extension LessonLog {
    /// Minutes taught per student in a month such as "2026-12", most first. Lessons with no student
    /// folder are counted under "Other".
    static func monthlyMinutes(csv: String, month: String) -> [(student: String, minutes: Int)] {
        var totals: [String: Int] = [:]
        for line in csv.split(whereSeparator: \.isNewline).dropFirst() {
            let fields = fields(String(line))
            guard fields.count >= 5, fields[0].hasPrefix(month + "-"), let minutes = Int(fields[3]) else { continue }
            let student = fields[4].isEmpty ? "Other" : fields[4]
            totals[student, default: 0] += minutes
        }
        return totals.map { ($0.key, $0.value) }
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.student < $1.student }
    }

    /// "45m", "2h", "6h 30m".
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// The fields of one CSV row, honouring quoted fields with doubled quotes.
    static func fields(_ line: String) -> [String] {
        var result: [String] = [], current = "", quoted = false
        var characters = Array(line)[...]
        while let character = characters.popFirst() {
            if quoted {
                if character == "\"" {
                    if characters.first == "\"" { current.append("\""); characters.removeFirst() } else { quoted = false }
                } else {
                    current.append(character)
                }
            } else if character == "\"" {
                quoted = true
            } else if character == "," {
                result.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        result.append(current)
        return result
    }
}

/// The top bar floats above every app so the time and lesson stay in view, and steps aside when the
/// pointer comes near it over an app window, so tabs and toolbars underneath can still be reached.
public enum TopBarReveal {
    public static let margin: Double = 14

    public static func stepsAside(pointer: CGPoint, bar: CGRect, windowBeneath: Bool, margin: Double = margin) -> Bool {
        windowBeneath && bar.insetBy(dx: -margin, dy: -margin).contains(pointer)
    }

    /// A window frame from the window server (origin top left of the main display) in screen
    /// coordinates (origin bottom left).
    public static func screenRect(fromWindowServer rect: CGRect, mainDisplayHeight: Double) -> CGRect {
        CGRect(x: rect.minX, y: mainDisplayHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Where the top bar goes. On a display with a camera notch and a menu bar that hides itself, it sits just
/// below the menu bar's strip, split either side of the camera like the macOS menu bar, so the menu bar
/// slides down above it rather than over it. Otherwise it sits below the menu bar.
public enum TopBarLayout {
    public enum Placement: Equatable, Sendable {
        /// The strip just below the menu bar's, a little taller than it, and the clear gap lined up with the camera
        /// in the strip's own coordinates, from its left edge.
        case split(strip: CGRect, gap: ClosedRange<Double>)
        case below
    }

    /// Clear space kept either side of the camera.
    public static let notchMargin: Double = 12
    /// Space between the menu bar's strip and the top bar beneath it.
    public static let menuBarGap: Double = 2
    /// How much taller the split bar is than the menu bar's strip.
    public static let extraHeight: Double = 8

    public static func placement(screen: CGRect, leftOfNotch: CGRect?, rightOfNotch: CGRect?,
                                 menuBarHides: Bool) -> Placement {
        guard menuBarHides, let left = leftOfNotch, let right = rightOfNotch,
              right.minX > left.maxX, left.height >= 24 else { return .below }
        let height = left.height + extraHeight
        let strip = CGRect(x: screen.minX, y: left.minY - height - menuBarGap, width: screen.width, height: height)
        return .split(strip: strip, gap: (left.maxX - screen.minX - notchMargin)...(right.minX - screen.minX + notchMargin))
    }
}
