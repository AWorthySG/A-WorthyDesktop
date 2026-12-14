import CoreGraphics
import Foundation

// Platform-neutral rules for the launcher shortcut, launcher shortcuts, work modes and the agenda.
// AppKit, Carbon and EventKit code in DesktopFeatures calls into these types, so the rules run in tests on any platform.

/// Fixed key combinations that open the launcher from any app.
/// The list leaves out combinations that macOS reserves by default: ⌘Space (Spotlight),
/// ⌃Space (input sources) and ⌘⌥Space (Finder search).
public enum LauncherHotkey: String, Codable, CaseIterable, Identifiable, Sendable {
    case optionSpace, controlOptionSpace, commandShiftSpace

    public var id: Self { self }

    public var label: String {
        switch self {
        case .optionSpace: "⌥ Space"
        case .controlOptionSpace: "⌃⌥ Space"
        case .commandShiftSpace: "⌘⇧ Space"
        }
    }

    /// Carbon virtual key code (`kVK_Space`).
    public var keyCode: UInt32 { 49 }

    /// Carbon modifier mask: `cmdKey` 0x0100, `shiftKey` 0x0200, `optionKey` 0x0800, `controlKey` 0x1000.
    public var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: 0x0800
        case .controlOptionSpace: 0x1000 | 0x0800
        case .commandShiftSpace: 0x0100 | 0x0200
        }
    }
}

public enum ShortcutError: LocalizedError, Equatable {
    case invalidAddress, invalidName, notAFolder, notADocument

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "Enter a web address that starts with https:// or http://."
        case .invalidName: "Give the shortcut a name of 1 to 60 characters."
        case .notAFolder: "Choose a folder."
        case .notADocument: "Choose a file, not a folder."
        }
    }
}

/// A launcher entry that opens a folder, a document or a website instead of an application.
public struct LauncherShortcut: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case folder, document, website

        public var symbol: String {
            switch self {
            case .folder: "folder"
            case .document: "doc.text"
            case .website: "globe"
            }
        }
    }

    public let id: UUID
    public var name: String
    public let kind: Kind
    /// The absolute path for folders and documents. The full address for websites.
    public let location: String
    /// Security-scoped bookmark for folders and documents, so the shortcut follows a moved item.
    public var bookmark: Data?

    public init(id: UUID = UUID(), name: String, kind: Kind, location: String, bookmark: Data? = nil) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(trimmed.count) else { throw ShortcutError.invalidName }
        self.id = id
        self.name = trimmed
        self.kind = kind
        self.location = location
        self.bookmark = bookmark
    }

    /// Builds a website shortcut. Adds `https://` when the address has no scheme.
    /// The name defaults to the host, for example "drive.google.com".
    public static func website(name: String?, address: String, id: UUID = UUID()) throws -> LauncherShortcut {
        let url = try normalizedWebAddress(address)
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try LauncherShortcut(id: id, name: (label?.isEmpty == false ? label : url.host) ?? "",
                                    kind: .website, location: url.absoluteString)
    }

    public static func normalizedWebAddress(_ address: String) throws -> URL {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { throw ShortcutError.invalidAddress }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, host.contains(".") || host == "localhost"
        else { throw ShortcutError.invalidAddress }
        return url
    }

    /// Whether the shortcut name or location contains the query, ignoring case and accents.
    public func matches(_ query: String) -> Bool {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let place = kind == .website ? location : (location as NSString).lastPathComponent
        return name.range(of: search, options: options) != nil || place.range(of: search, options: options) != nil
    }
}

/// How a work mode sets the A-Worthy appearance.
public enum ModeAppearance: String, Codable, CaseIterable, Sendable {
    case unchanged, system, light, dark

    public var label: String {
        switch self {
        case .unchanged: "Keep current appearance"
        case .system: "Follow macOS"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// A saved launcher set-up: favourite apps, visible shortcuts and an appearance.
public struct WorkMode: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var symbol: String
    public var appearance: ModeAppearance
    public var favoriteApplications: [UUID]
    /// Shortcuts shown while the mode is active. An empty list shows every shortcut.
    public var shortcuts: [UUID]

    public init(id: UUID = UUID(), name: String, symbol: String, appearance: ModeAppearance = .unchanged,
                favoriteApplications: [UUID] = [], shortcuts: [UUID] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.appearance = appearance
        self.favoriteApplications = favoriteApplications
        self.shortcuts = shortcuts
    }

    /// Starting modes. Fixed identifiers keep them stable across launches and restores.
    public static let defaults: [WorkMode] = [
        WorkMode(id: UUID(uuidString: "6A0F1E2C-0001-4A57-9C1D-00000000A001")!, name: "Teaching",
                 symbol: "person.3", appearance: .light),
        WorkMode(id: UUID(uuidString: "6A0F1E2C-0002-4A57-9C1D-00000000A002")!, name: "Marking",
                 symbol: "checkmark.seal", appearance: .light),
        WorkMode(id: UUID(uuidString: "6A0F1E2C-0003-4A57-9C1D-00000000A003")!, name: "Personal",
                 symbol: "house", appearance: .system),
    ]

    /// The favourites and visible shortcuts this mode produces for the current launcher contents.
    /// Saved identifiers for removed apps or shortcuts are ignored.
    public func resolve(applications: [UUID], shortcuts available: [UUID]) -> (favorites: Set<UUID>, visibleShortcuts: Set<UUID>) {
        let favorites = Set(favoriteApplications).intersection(applications)
        let chosen = Set(shortcuts).intersection(available)
        return (favorites, chosen.isEmpty ? Set(available) : chosen)
    }

    /// A copy of the mode that records the given favourites and shortcuts, in launcher order.
    public func capturing(favorites: [UUID], shortcuts visible: [UUID]) -> WorkMode {
        var copy = self
        copy.favoriteApplications = favorites
        copy.shortcuts = visible
        return copy
    }
}

public struct AgendaEvent: Codable, Equatable, Sendable {
    public var title: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    /// The online lesson link, if the event has one. Optional so older snapshots still decode.
    public var joinURL: URL?

    public init(title: String, start: Date, end: Date, allDay: Bool = false, joinURL: URL? = nil) {
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.joinURL = joinURL
    }
}

public struct AgendaTask: Codable, Equatable, Sendable {
    public var title: String
    public var due: Date?
    /// True when the reminder has a due date but no time. `nil` when it has no due date.
    public var allDay: Bool?

    public init(title: String, due: Date?, allDay: Bool? = nil) {
        self.title = title
        self.due = due
        self.allDay = allDay
    }
}

/// Today's calendar events and open reminders, read from EventKit by the app.
public struct AgendaSnapshot: Codable, Equatable, Sendable {
    public var events: [AgendaEvent]
    public var tasks: [AgendaTask]
    public var generated: Date

    public init(events: [AgendaEvent] = [], tasks: [AgendaTask] = [], generated: Date = Date()) {
        self.events = events
        self.tasks = tasks
        self.generated = generated
    }

    /// The timed event in progress, or else the next timed event that starts later today.
    /// All-day events are skipped because they have no start time to count down to.
    public func nextEvent(at now: Date, calendar: Calendar = .current) -> AgendaEvent? {
        let timed = events.filter { !$0.allDay && $0.end > now }
        if let current = timed.filter({ $0.start <= now }).min(by: { $0.end < $1.end }) { return current }
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return nil }
        return timed.filter { $0.start > now && $0.start < endOfDay }.min { $0.start < $1.start }
    }

    /// Reminders due today or overdue, earliest first, then undated ones, up to `limit`.
    public func todayTasks(at now: Date, limit: Int = 5, calendar: Calendar = .current) -> [AgendaTask] {
        guard limit > 0, let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        else { return [] }
        let dated = tasks.filter { ($0.due ?? .distantFuture) < endOfDay }
            .sorted { ($0.due!, $0.title) < ($1.due!, $1.title) }
        let undated = tasks.filter { $0.due == nil }.sorted { $0.title < $1.title }
        return Array((dated + undated).prefix(limit))
    }

    /// A short label for the top bar: "Now", "in 25 min" or "in 1 h 5 min".
    public static func countdown(to event: AgendaEvent, at now: Date) -> String {
        guard event.start > now else { return "Now" }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }
}

/// Where the launcher opens: centred across the screen, a little below the top, as Spotlight does.
public enum LauncherPlacement {
    public static func frame(in visible: CGRect, size: CGSize) -> CGRect {
        let width = min(size.width, visible.width - 32)
        let x = visible.midX - width / 2
        let top = visible.maxY - max(48, visible.height * 0.16)
        let y = max(visible.minY, top - size.height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: size.height)
    }
}

/// The clock text in the top bar: the day, the date and the time, such as "Wed 2 Dec 4:35 pm".
/// A narrow bar drops the month to save space.
public enum TopBarClock {
    public static func text(for date: Date, compact: Bool, stacked: Bool = false,
                            locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated).day()
        if !compact { style = style.month(.abbreviated) }
        let time = Date.FormatStyle(locale: locale, timeZone: timeZone).hour().minute()
        return date.formatted(style) + (stacked ? "\n" : "  ") + date.formatted(time)
    }

    /// The same moment written out for VoiceOver, such as "Wednesday, 2 December, 4:35 pm".
    public static func spokenText(for date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone)
            .weekday(.wide).day().month(.wide).hour().minute())
    }
}

/// Control-Option and a number open the top bar's app buttons, in the order they appear.
public enum QuickAppShortcut {
    /// Carbon virtual key codes for the number keys 1 to 9 (`kVK_ANSI_1` … `kVK_ANSI_9`).
    private static let digitKeyCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// Carbon modifier mask for Control-Option.
    public static let modifiers: UInt32 = 0x1000 | 0x0800

    /// The key for the button at `index` (0-based), or nil past the ninth button.
    public static func keyCode(at index: Int) -> UInt32? {
        digitKeyCodes.indices.contains(index) ? digitKeyCodes[index] : nil
    }

    public static func label(at index: Int) -> String? {
        keyCode(at: index) == nil ? nil : "⌃⌥\(index + 1)"
    }
}
