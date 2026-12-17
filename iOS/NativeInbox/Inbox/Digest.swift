import Foundation
import UserNotifications

/// Fixed IDs replace only Inbox summaries. A schedule never embeds a preview.
enum Digest {
    static let lesson = "inbox.summary.lesson"
    static let morning = "inbox.summary.morning"
    static let evening = "inbox.summary.evening"
    static let replies = "inbox.summary.replies"
    static let ids = Set([lesson, morning, evening, replies])

    static func requests(_ prefs: InboxPreferences, replies count: Int, lessonCount: Int,
                         now: Date = Date()) -> [UNNotificationRequest] {
        var items: [UNNotificationRequest] = []
        func request(_ id: String, _ title: String, _ body: String, _ trigger: UNNotificationTrigger) {
            let c = UNMutableNotificationContent()
            c.title = title
            c.body = body
            c.threadIdentifier = "aw.briefing"
            items.append(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
        }
        func daily(_ hour: Int) -> UNCalendarNotificationTrigger {
            UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: hour, minute: 0), repeats: true)
        }
        if prefs.morningBrief {
            request(morning, "Morning briefing", "Review today’s alerts and follow-ups in A-Worthy Inbox.", daily(8))
        }
        if prefs.eveningBrief {
            request(evening, "Evening briefing", "Catch up on today’s messages and saved items.", daily(20))
        }
        if count > 0 {
            request(replies, "Needs a reply", "Review your outstanding follow-ups in A-Worthy Inbox.", daily(18))
        }
        if prefs.isTeaching(at: now), let until = prefs.teachingUntil {
            let message = lessonCount == 1 ? "1 alert during class." : "\(lessonCount) alerts during class."
            request(lesson, "Class finished", message + " Tap for your recap.",
                    UNTimeIntervalNotificationTrigger(timeInterval: max(1, until.timeIntervalSince(now)), repeats: false))
        }
        return items
    }

    static func matches(_ item: UNNotificationRequest, _ wanted: UNNotificationRequest) -> Bool {
        guard item.identifier == wanted.identifier, item.content.body == wanted.content.body,
              item.content.title == wanted.content.title else { return false }
        if let a = item.trigger as? UNCalendarNotificationTrigger, let b = wanted.trigger as? UNCalendarNotificationTrigger {
            return a.repeats && b.repeats && a.dateComponents.hour == b.dateComponents.hour
                && a.dateComponents.minute == b.dateComponents.minute
        }
        // Always replace the active lesson with a fresh interval to its fixed end.
        return false
    }
}

/// Serialise updates from Shortcuts and the dashboard. A new arrival cannot
/// overwrite a newer lesson count with an older one.
actor SummaryScheduler {
    static let shared = SummaryScheduler()
    private var task: Task<Bool, Never>?

    func refresh() async -> Bool {
        let previous = task
        let next = Task {
            _ = await previous?.value
            return await Self.sync()
        }
        task = next
        return await next.value
    }

    private static func sync() async -> Bool {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        let store = InboxStore.shared
        do {
            let prefs = try await store.preferences()
            let count = try await store.replyCount()
            let pending = await center.pendingNotificationRequests().filter { Digest.ids.contains($0.identifier) }
            var received = 0
            if let start = prefs.teachingStarted, let end = prefs.teachingUntil, prefs.isTeaching() {
                received = try await store.sessionCount(from: start, through: end)
            }
            let desired = Digest.requests(prefs, replies: count, lessonCount: received)
            let remove = Set(pending.map(\.identifier)).subtracting(desired.map(\.identifier))
            if !remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(remove)) }
            if count == 0 { center.removeDeliveredNotifications(withIdentifiers: [Digest.replies]) }
            if !desired.isEmpty {
                let status = await center.notificationSettings().authorizationStatus
                guard status == .authorized || status == .provisional else { return false }
            }
            for item in desired where !pending.contains(where: { Digest.matches($0, item) }) {
                try await center.add(item)
            }
            return true
        } catch { return false }
        #else
        return true
        #endif
    }
}
