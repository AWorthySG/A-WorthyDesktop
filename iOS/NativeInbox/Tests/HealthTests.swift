import Foundation
import UserNotifications

@main
struct HealthTests {
    static func main() throws {
        typealias Health = InboxHealth
        let suite = "aw.inbox.health.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let date = Date(timeIntervalSinceReferenceDate: 750_000_000.123)
        let nextDate = date.addingTimeInterval(1)
        for source in Source.allCases {
            precondition(Health.receipt(source, defaults: defaults) == nil)
            Health.record(source, at: date, outcome: .imported, defaults: defaults)
            Health.record(source, at: nextDate, outcome: .requested, defaults: defaults)
            // A newer request finishes before the first one fails.
            Health.record(source, at: date, outcome: .failed, defaults: defaults)
            Health.record(source, at: nextDate, outcome: .imported, defaults: defaults)
            let last = Health.receipt(source, defaults: defaults)
            precondition(last == Health.Receipt(date: nextDate, outcome: .requested, lastFailure: date))
        }
        let after = nextDate.addingTimeInterval(1)
        Health.record(.mail, at: after, outcome: .held, defaults: defaults)
        precondition(Health.receipt(.mail, defaults: defaults)?.outcome == .held)
        precondition(Health.receipt(.telegram, defaults: defaults)?.outcome == .requested)
        let records = defaults.persistentDomain(forName: suite)!
        precondition(records.count == Source.allCases.count)
        for case let bytes as Data in records.values {
            let fields = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            precondition(Set(fields.keys) == ["date", "outcome", "lastFailure"])
        }
        print("PASS  Local health status for all sources, out-of-order completion and metadata-only diagnostics")

        let first = InboxEntry(source: .telegram, title: "", subtitle: "", body: "", date: date)
        let second = InboxEntry(source: .mail, title: "", subtitle: "", body: "", date: nextDate)
        let snoozed = InboxEntry(source: .messages, title: "", subtitle: "", body: "", date: date,
                                 snoozedUntil: date.addingTimeInterval(900))
        let entries = [first, second, snoozed]
        precondition(Health.deliveryLags(entries: entries, delivered: []).isEmpty)
        let lags = Health.deliveryLags(entries: entries, delivered: [
            (second.id, nextDate.addingTimeInterval(3)),
            (snoozed.id, date.addingTimeInterval(901)),
            (UUID(), date.addingTimeInterval(20)),
            (first.id, date.addingTimeInterval(0.25))
        ])
        precondition(lags == [0.25, 3])
        let skewed = Health.deliveryLags(entries: entries, delivered: [
            (second.id, date), (first.id, date), (snoozed.id, nextDate)
        ])
        precondition(skewed == [0])
        print("PASS  Import-to-delivery timing excludes snoozes, unmatched IDs and negative intervals")

        for source in Source.allCases {
            Health.recordClear(source, at: nextDate, count: 0, defaults: defaults)
            Health.recordClear(source, at: date, count: 42, defaults: defaults)
            precondition(Health.lastClear(source, defaults: defaults) == Health.Clear(date: nextDate, count: 0))
            let alert = InboxEntry(source: source, title: "Private", subtitle: "", body: "", date: date)
            let observed = Health.observeDeliveries(entries: [alert, snoozed],
                delivered: [(alert.id, after), (snoozed.id, after), (UUID(), date)], defaults: defaults)
            precondition(observed == [2])
            Health.observeDeliveries(entries: [alert], delivered: [(alert.id, nextDate)], defaults: defaults)
            precondition(Health.lastDelivery(source, defaults: defaults) == Health.DeliveryTime(date: after, seconds: 2))
        }
        for (key, value) in defaults.persistentDomain(forName: suite)! where key.hasPrefix("health.clear.") || key.hasPrefix("health.delivery.") {
            let fields = try JSONSerialization.jsonObject(with: value as! Data) as! [String: Any]
            precondition(Set(fields.keys) == ["date", key.hasPrefix("health.clear.") ? "count" : "seconds"])
        }
        print("PASS  Per-app last confirmed delivery and auto-clear count, out-of-order protection and metadata only")

        // A wrapped XML fixture contains no real signing information.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.up))
        let expiry = now.addingTimeInterval(7 * 86400)
        let xml = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": expiry],
                                                     format: .xml, options: 0)
        let profile = Data([0x30, 0x82, 0x09, 0xff]) + xml + Data([0x00, 0x81, 0x82])
        precondition(Health.expiration(in: profile) == expiry)
        precondition(Health.expiration(in: Data()) == nil)
        precondition(Health.expiration(in: Data("<plist>".utf8)) == nil)
        precondition(Health.expiration(in: Data("<plist><dict></dict></plist>".utf8)) == nil)
        precondition(Health.expiration(in: Data("<plist><dict><key>ExpirationDate</key><string>bad</string></dict></plist>".utf8)) == nil)

        precondition(Health.reminderDate(for: expiry, paired: true) == expiry.addingTimeInterval(-86400))
        precondition(Health.reminderDate(for: expiry, paired: false) == expiry.addingTimeInterval(-172800))
        let reminder = Health.reminderDate(for: expiry)
        precondition(expiry.timeIntervalSince(reminder) == 48 * 60 * 60)
        precondition(Health.reminder(for: expiry, now: reminder) == nil)
        precondition(Health.reminder(for: expiry, now: expiry) == nil)
        let request = Health.reminder(for: expiry, now: now)!
        precondition(Health.matches(request, expiry: expiry))
        precondition(request.identifier == Health.renewalID)
        precondition(request.content.userInfo.isEmpty && request.content.badge == nil)
        precondition(!Health.matches(request, expiry: expiry.addingTimeInterval(86400)))
        let renewed = Health.reminder(for: expiry.addingTimeInterval(86400), now: now)!
        precondition(renewed.identifier == request.identifier)
        let other = UNNotificationRequest(identifier: "other", content: request.content, trigger: request.trigger)
        precondition(!Health.matches(other, expiry: expiry))
        print("PASS  Profile expiry parsing, unavailable or expired profiles and paired and manual reminder timing")
    }
}
