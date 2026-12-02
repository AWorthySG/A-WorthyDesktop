import Foundation

// Rules for lessons: online lesson links, automatic work modes, lesson-start nudges, quick reminders
// and student folders. The AppKit and EventKit code in DesktopFeatures calls into these.

/// Finds the online lesson link in a calendar event's URL, location or notes.
public enum LessonLink {
    /// Hosts of online lesson services, matched on the host or any subdomain of it.
    public static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                               "thelessonspace.com", "lessonspace.com", "room.sh", "webex.com", "whereby.com"]

    /// The first lesson link among `texts`, in order. Other links, such as a school website, are ignored.
    public static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) where !text.isEmpty {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url, isLesson(url) { return url }
            }
        }
        return nil
    }

    public static func isLesson(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

/// Which work mode the calendar asks for.
public enum ScheduledMode: Equatable, Sendable {
    case teaching, marking, free

    /// The default mode name each case switches to.
    public var modeName: String {
        switch self {
        case .teaching: "Teaching"
        case .marking: "Marking"
        case .free: "Personal"
        }
    }

    /// Marking during an event whose title mentions marking, Teaching during any other timed event,
    /// otherwise free. All-day events never switch modes.
    public static func at(_ now: Date, events: [AgendaEvent]) -> ScheduledMode {
        let current = events.filter { !$0.allDay && $0.start <= now && now < $0.end }
        guard !current.isEmpty else { return .free }
        let marking = current.contains {
            $0.title.range(of: "marking", options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return marking ? .marking : .teaching
    }
}

public extension AgendaEvent {
    /// Identifies one occurrence of an event, so a nudge is shown once.
    var occurrenceKey: String { title + "|" + String(Int(start.timeIntervalSince1970)) }
}

/// Lessons that are about to start.
public enum LessonNudge {
    public static let lead: TimeInterval = 5 * 60

    /// Timed events starting within `lead` of `now` that have not been nudged yet, earliest first.
    /// An event already under way is not nudged.
    public static func due(_ events: [AgendaEvent], at now: Date, lead: TimeInterval = lead,
                           alreadyNudged: Set<String>) -> [AgendaEvent] {
        events.filter { !$0.allDay && $0.start > now && $0.start.timeIntervalSince(now) <= lead
            && !alreadyNudged.contains($0.occurrenceKey) }
            .sorted { $0.start < $1.start }
    }
}

/// A reminder typed into the launcher, for example "remind call the bookshop 4pm".
public struct QuickReminder: Equatable, Sendable {
    public var title: String
    public var due: Date?

    public init(title: String, due: Date?) {
        self.title = title
        self.due = due
    }

    private static let prefixes = ["remind me to ", "remind me ", "remind "]

    /// Reads launcher text that starts with "remind". Returns nil for any other text or when nothing
    /// is left to remind about. The first date or time in the text becomes the due date.
    public static func parse(_ text: String, now: Date = Date()) -> QuickReminder? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = prefixes.first(where: { trimmed.lowercased().hasPrefix($0) }) else { return nil }
        var body = String(trimmed.dropFirst(prefix.count))
        var due: Date?
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let match = detector.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
           let detected = match.date, let range = Range(match.range, in: body) {
            // The detector reads "tomorrow" and "4pm" against the real clock; move the result onto `now`'s day.
            let calendar = Calendar.current
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()),
                                               to: calendar.startOfDay(for: detected)).day ?? 0
            let time = calendar.dateComponents([.hour, .minute, .second], from: detected)
            let date = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now))
                .flatMap { calendar.date(byAdding: time, to: $0) } ?? detected
            // "4pm" after 4pm means tomorrow, not an overdue reminder.
            due = date < now && calendar.isDate(date, inSameDayAs: now)
                ? calendar.date(byAdding: .day, value: 1, to: date) : date
            body.removeSubrange(range)
        }
        let title = body
            .replacingOccurrences(of: #"\s+(at|on|by)\s*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !title.isEmpty else { return nil }
        return QuickReminder(title: String(title.prefix(200)), due: due)
    }
}

/// Matches lessons to student or class folders by name.
public enum StudentFolders {
    /// The folder whose name appears as whole words in the event title, ignoring case and accents.
    /// The longest name wins, so "Mia Lee" beats "Mia". Names shorter than two letters never match.
    public static func match(eventTitle: String, folderNames: [String]) -> String? {
        let title = normalized(eventTitle)
        return folderNames
            .filter { normalized($0).count >= 2 }
            .filter { title.range(of: #"(^|[^\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: normalized($0))
                                  + #"($|[^\p{L}\p{N}])"#, options: .regularExpression) != nil }
            .max { normalized($0).count < normalized($1).count }
    }

    /// Folder names that contain the query, for launcher search.
    public static func search(_ query: String, in folderNames: [String]) -> [String] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard search.count >= 2 else { return [] }
        return folderNames.filter { $0.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public extension AgendaSnapshot {
    /// The lesson to offer Join for: one with a lesson link that is under way or starts within `window`.
    func joinableEvent(at now: Date, window: TimeInterval = 15 * 60) -> AgendaEvent? {
        events.filter { event in
            guard !event.allDay, event.joinURL != nil, event.end > now else { return false }
            return event.start <= now || event.start.timeIntervalSince(now) <= window
        }
        .min { $0.start < $1.start }
    }
}

/// Links the widget uses to ask the app to open a lesson's folder, so no file paths are shared with it.
public enum LessonFolderLink {
    public static let scheme = "aworthydesktop"
    public static let host = "lesson-folder"

    public static func url(for event: AgendaEvent) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.queryItems = [URLQueryItem(name: "title", value: event.title)]
        return parts.url
    }

    /// The lesson title in a link made by `url(for:)`, or nil for any other link.
    public static func eventTitle(in url: URL) -> String? {
        guard url.scheme == scheme, url.host == host,
              let title = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "title" })?.value, !title.isEmpty
        else { return nil }
        return title
    }
}

public extension AgendaSnapshot {
    /// Moments the next-lesson widget should redraw: each lesson's start, end and the Join window
    /// opening, plus every 15 minutes for the countdown, over the next `hours`.
    func widgetRefreshDates(from now: Date, hours: Int = 6) -> [Date] {
        let horizon = now.addingTimeInterval(Double(hours) * 3600)
        var dates = Set((0...(hours * 4)).map { now.addingTimeInterval(Double($0) * 900) })
        for event in events where !event.allDay {
            for moment in [event.start.addingTimeInterval(-15 * 60), event.start, event.end] where moment > now && moment < horizon {
                dates.insert(moment)
            }
        }
        return dates.sorted()
    }
}
