import Foundation
import UserNotifications

@main
struct WorkflowTests {
    enum Failure: Error { case timeout }
    @MainActor static func waitFor(_ test: () -> Bool) async throws {
        for _ in 0..<250 {
            if test() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Failure.timeout
    }

    @MainActor static func main() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("workflow-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = InboxStore(directory: root)
        var events = [InboxHealth.Outcome]()
        var posted = [Banner]()
        let track: (Source, Date, InboxHealth.Outcome) -> Void = { _, _, event in events.append(event) }
        let send: (Banner) async throws -> Void = { posted.append($0) }
        let prefix = "com.apple.mobilemail|AW2|Club|AW2||AW2|"
        try await store.setMode(.development)
        for _ in 0..<2 {
            try await Delivery.receive(prefix + "Meeting", enabled: true, store: store, record: track, post: send)
        }
        let first = try await store.load()[0]
        precondition(events == [.imported, .held] && posted.isEmpty)
        try await store.toggleVIP(first)
        try await Delivery.receive(prefix + "Friday", enabled: true, store: store, record: track, post: send)
        precondition(posted.count == 1 && events.suffix(2) == [.imported, .requested])
        let vip = try await store.load()[0]
        precondition(vip.conversationKey == first.conversationKey)
        let live = posted[0].request()
        precondition(live.content.categoryIdentifier == InboxAction.category)
        precondition(InboxAction.notificationCategory.actions.allSatisfy { $0.options.contains(.authenticationRequired) })
        let sample = try Banner.sample(.mail).request()
        precondition(sample.content.categoryIdentifier.isEmpty)
        do {
            try await Delivery.receive(prefix + "Change", enabled: true, store: store, record: track) { _ in
                throw DeliveryIssue.permission
            }
            fatalError("Missing permission failure")
        } catch DeliveryIssue.permission {}
        let stored = try await store.load()
        precondition(events.suffix(2) == [.imported, .failed] && stored.count == 3)
        print("PASS  Muted imports, deduplication, VIP override, live status, failed banner and authenticated actions")

        var reminders = [UUID: TimeInterval]()
        var removed = Set<UUID>()
        var deny = false
        var badgeChanges = 0
        let alerts = InboxAlerts(schedule: { entry, delay in
            guard !deny else { throw DeliveryIssue.permission }
            reminders[entry.id] = delay
        }, remove: { ids, pending in
            removed.formUnion(ids)
            if pending { for id in ids { reminders[id] = nil } }
        }, badge: { badgeChanges += 1 })
        let model = InboxModel(store: store, alerts: alerts)
        await model.handle(.save, id: vip.id)
        precondition(model.entries.contains { $0.id == vip.id && $0.saved })
        await model.handle(.later, id: vip.id)
        precondition((895...900).contains(reminders[vip.id] ?? 0))
        let sleepy = model.entries.first { $0.id == vip.id }!
        precondition(sleepy.isSnoozed() && removed == [vip.id])
        await model.handle(.read, id: first.id)
        precondition(removed == [vip.id, first.id] && reminders.count == 1)
        let unread = try await store.unreadCount()
        precondition(unread == 2)
        let only = InboxAlerts.identifiers([vip.id])
        precondition(only == [live.identifier] && !only.contains(sample.identifier) && !only.contains(InboxHealth.renewalID))
        model.dismiss(sleepy)
        try await waitFor { model.entries.count == 2 }
        precondition(reminders.isEmpty)
        model.restore(sleepy)
        try await waitFor { model.entries.count == 3 }
        precondition(reminders[vip.id] != nil)
        model.snooze(sleepy, until: nil)
        try await waitFor { !model.entries.contains { $0.isSnoozed() } }
        precondition(reminders.isEmpty)
        deny = true
        await model.handle(.later, id: first.id)
        precondition(model.problem != nil && !model.entries.contains { $0.isSnoozed() })
        model.removeVIP(first.conversationKey)
        model.setMode(.personal)
        try await waitFor { model.preferences.mode == .personal }
        precondition(model.preferences.vipKeys.isEmpty && badgeChanges > 0)
        print("PASS  Real receipt IDs only, badge updates, read, snooze, dismissal, undo, cancellation, rollback and modes")
    }
}
