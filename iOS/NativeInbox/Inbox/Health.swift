import Foundation
import UserNotifications

/// Local diagnostics hold dates, durations, counts and outcomes only. Samples bypass this path.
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

    struct Clear: Codable, Equatable {
        let date: Date
        let count: Int
    }

    struct DeliveryTime: Codable, Equatable {
        let date: Date
        let seconds: TimeInterval
    }

    private static func clearKey(_ source: Source) -> String { "health.clear.v1." + source.rawValue }
    private static func deliveryKey(_ source: Source) -> String { "health.delivery.v1." + source.rawValue }

    static func lastClear(_ source: Source, defaults: UserDefaults = .standard) -> Clear? {
        guard let data = defaults.data(forKey: clearKey(source)) else { return nil }
        return try? JSONDecoder().decode(Clear.self, from: data)
    }

    static func lastDelivery(_ source: Source, defaults: UserDefaults = .standard) -> DeliveryTime? {
        guard let data = defaults.data(forKey: deliveryKey(source)) else { return nil }
        return try? JSONDecoder().decode(DeliveryTime.self, from: data)
    }

    static func recordClear(_ source: Source, at date: Date, count: Int, defaults: UserDefaults = .standard) {
        guard count >= 0, date.timeIntervalSinceReferenceDate.isFinite else { return }
        let updated = lock.withLock { () -> Bool in
            guard date > (lastClear(source, defaults: defaults)?.date ?? .distantPast),
                  let data = try? JSONEncoder().encode(Clear(date: date, count: count)) else { return false }
            defaults.set(data, forKey: clearKey(source))
            return true
        }
        if updated { NotificationCenter.default.post(name: changed, object: nil) }
    }

    // Match by receipt only in memory. Never persist an ID, title, sender or content.
    // Exclude snoozes even when already due, and ignore samples and clock skew.
    private static func timings(entries: [InboxEntry], delivered: [(UUID, Date)]) -> [(Source, DeliveryTime)] {
        guard !delivered.isEmpty else { return [] }
        var imports = [UUID: (Source, Date)]()
        for entry in entries where entry.snoozedUntil == nil { imports[entry.id] = (entry.source, entry.date) }
        return delivered.compactMap { id, date in
            guard let (source, start) = imports[id] else { return nil }
            let seconds = date.timeIntervalSince(start)
            guard seconds.isFinite && seconds >= 0 else { return nil }
            return (source, DeliveryTime(date: date, seconds: seconds))
        }
    }

    static func deliveryLags(entries: [InboxEntry], delivered: [(UUID, Date)]) -> [TimeInterval] {
        timings(entries: entries, delivered: delivered).map { $0.1.seconds }.sorted()
    }

    // Keep one most recent confirmed measurement per app even after its alerts
    // are cleared. A successful banner request alone is not evidence of delivery.
    @discardableResult
    static func observeDeliveries(entries: [InboxEntry], delivered: [(UUID, Date)],
                                  defaults: UserDefaults = .standard) -> [TimeInterval] {
        let measured = timings(entries: entries, delivered: delivered)
        var latest = [Source: DeliveryTime]()
        for (source, measurement) in measured where measurement.date > (latest[source]?.date ?? .distantPast) {
            latest[source] = measurement
        }
        lock.withLock {
            for (source, measurement) in latest {
                guard measurement.date > (lastDelivery(source, defaults: defaults)?.date ?? .distantPast),
                      let data = try? JSONEncoder().encode(measurement) else { continue }
                defaults.set(data, forKey: deliveryKey(source))
            }
        }
        return measured.map { $0.1.seconds }.sorted()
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

    // A paired Mac starts at 48 h. Leave one day for automatic retries before warning.
    static let pairedKey = "Inbox.renewal.pairedMac"
    static var paired: Bool { UserDefaults.standard.bool(forKey: pairedKey) }

    static func reminderDate(for expiry: Date, paired: Bool = InboxHealth.paired) -> Date {
        expiry.addingTimeInterval(paired ? -86_400 : -172_800)
    }

    static func reminder(for expiry: Date, now: Date) -> UNNotificationRequest? {
        let date = reminderDate(for: expiry)
        guard date > now else { return nil }
        let content = UNMutableNotificationContent()
        content.title = paired ? "Check Inbox renewal" : "Renew A-Worthy Inbox"
        content.body = paired
            ? "Less than a day left. Connect your iPhone to your Mac and check Auto-renew in A-Worthy Desktop."
            : "Your build expires in two days. Reinstall it from your Mac with the same signing team and app ID."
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
        // A previously delivered warning belongs to the old build after a verified update.
        if let expiry, reminderDate(for: expiry) > Date() {
            center.removeDeliveredNotifications(withIdentifiers: [renewalID])
        }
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
