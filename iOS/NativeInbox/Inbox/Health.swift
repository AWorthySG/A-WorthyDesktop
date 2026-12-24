import Foundation
import UserNotifications

/// The health record holds timestamps and outcomes only. Test alerts bypass this path.
enum InboxHealth {
    enum Outcome: String, Codable, Sendable {
        case imported, requested, held, failed
    }

    struct Receipt: Codable, Equatable, Sendable {
        let date: Date
        let outcome: Outcome
        var lastFailure: Date?
    }

    static let changed = Notification.Name("AWInboxHealthChanged")
    private static let lock = NSLock()
    private static func key(_ source: Source) -> String { "health.v1." + source.rawValue }

    static func receipt(_ source: Source, defaults: UserDefaults = .standard) -> Receipt? {
        guard let data = defaults.data(forKey: key(source)) else { return nil }
        return try? JSONDecoder().decode(Receipt.self, from: data)
    }

    static func record(_ source: Source, at date: Date, outcome: Outcome) {
        record(source, at: date, outcome: outcome, defaults: .standard)
    }

    static func record(_ source: Source, at date: Date, outcome: Outcome, defaults: UserDefaults) {
        // Several Shortcuts invocations can finish posting in reverse arrival order.
        guard date.timeIntervalSinceReferenceDate.isFinite else { return }
        let updated = lock.withLock { () -> Bool in
            let existing = receipt(source, defaults: defaults)
            var next = Receipt(date: date, outcome: outcome, lastFailure: existing?.lastFailure)
            if let existing, existing.date > date || (existing.date == date && outcome == .imported) {
                next = existing
            }
            if outcome == .failed, date > (next.lastFailure ?? .distantPast) {
                next.lastFailure = date
            }
            guard next != existing, let data = try? JSONEncoder().encode(next) else { return false }
            defaults.set(data, forKey: key(source))
            return true
        }
        if updated { NotificationCenter.default.post(name: changed, object: nil) }
    }

    // Times start when Shortcuts hands us the preview. A snooze can reuse the original
    // notification ID even after its due date, so exclude every such receipt.
    static func deliveryLags(entries: [InboxEntry], delivered: [(UUID, Date)]) -> [TimeInterval] {
        guard !delivered.isEmpty else { return [] }
        var imports = [UUID: Date]()
        for entry in entries where entry.snoozedUntil == nil { imports[entry.id] = entry.date }
        return delivered.compactMap { id, date -> TimeInterval? in
            guard let start = imports[id] else { return nil }
            let seconds = date.timeIntervalSince(start)
            return seconds.isFinite && seconds >= 0 ? seconds : nil
        }.sorted()
    }

    static let renewalID = "inbox.renewal"
    static let expiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let bytes = try? Data(contentsOf: url) else { return nil }
        return expiration(in: bytes)
    }()

    // A development profile is binary CMS wrapping a property list. This is only a
    // reminder date. Do not guess the date from build time if no profile is available.
    static func expiration(in bytes: Data) -> Date? {
        guard let opening = bytes.range(of: Data("<plist".utf8)),
              let closing = bytes.range(of: Data("</plist>".utf8), in: opening.upperBound..<bytes.endIndex),
              let profile = try? PropertyListSerialization.propertyList(
                from: bytes[opening.lowerBound..<closing.upperBound], format: nil) as? [String: Any],
              let date = profile["ExpirationDate"] as? Date, date.timeIntervalSinceReferenceDate.isFinite
        else { return nil }
        return date
    }

    static func reminderDate(for expiry: Date) -> Date { expiry.addingTimeInterval(-48 * 60 * 60) }

    static func reminder(for expiry: Date, now: Date) -> UNNotificationRequest? {
        let date = reminderDate(for: expiry)
        guard date > now else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Renew A-Worthy Inbox"
        content.body = "Your build expires in two days. Reinstall it from your Mac with the same signing team and app ID."
        // Anchor the reminder to an absolute instant, even across travel and daylight saving.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
        return UNNotificationRequest(identifier: renewalID, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    static func matches(_ request: UNNotificationRequest, expiry: Date) -> Bool {
        guard request.identifier == renewalID,
              let trigger = request.trigger as? UNCalendarNotificationTrigger, !trigger.repeats,
              let date = trigger.nextTriggerDate() else { return false }
        return abs(date.timeIntervalSince(reminderDate(for: expiry))) < 1
    }

    static func renewIfNeeded() async {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().first { $0.identifier == renewalID }
        guard let expiry, let request = reminder(for: expiry, now: Date()) else {
            if pending != nil { center.removePendingNotificationRequests(withIdentifiers: [renewalID]) }
            return
        }
        if let pending, matches(pending, expiry: expiry) { return }
        let permission = await center.notificationSettings().authorizationStatus
        guard permission == .authorized || permission == .provisional else {
            if pending != nil { center.removePendingNotificationRequests(withIdentifiers: [renewalID]) }
            return
        }
        // A stable identifier replaces the previous build's reminder. Setup checks
        // the actual pending request, so an unsuccessful attempt is never shown as scheduled.
        try? await center.add(request)
        #endif
    }
}
