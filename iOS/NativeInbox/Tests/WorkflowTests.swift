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
        precondition(InboxAction.notificationCategory.options.contains(.customDismissAction))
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
        let only = InboxAlerts.identifiers([vip.id], includeReminders: false)
        let reminder = Banner(vip, reminder: true)
        precondition(reminder.id == "inbox.live." + vip.id.uuidString)
        precondition(Banner.entryID(reminder.id) == vip.id && !only.contains(reminder.id))
        precondition(Set(InboxAlerts.identifiers([vip.id])) == [live.identifier, reminder.id])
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
        try await checkClearing(in: root.appending(path: "clearing"))
        try await checkRaces(in: root.appending(path: "races"))
    }

    @MainActor static func checkClearing(in directory: URL) async throws {
        let store = InboxStore(directory: directory)
        let stale = UUID()
        let start = Date()
        let read = InboxEntry(source: .mail, title: "Read", subtitle: "", body: "", read: true)
        let live = InboxEntry(source: .telegram, title: "New", subtitle: "", body: "", saved: true, needsReply: true)
        let unseen = InboxEntry(source: .mail, title: "Held", subtitle: "", body: "")
        let later = InboxEntry(source: .telegram, title: "Later", subtitle: "", body: "",
                               snoozedUntil: start.addingTimeInterval(3600))
        let reminder = InboxEntry(source: .mail, title: "Due", subtitle: "", body: "", read: true,
                                  snoozedUntil: start.addingTimeInterval(-5))
        for entry in [read, live, unseen, later, reminder] { try await store.insert(entry) }
        var cleared = Set<UUID>()
        var badges = 0
        let alerts = InboxAlerts(schedule: { _, _ in fatalError() }, remove: { ids, cancel in
            precondition(!cancel)
            cleared.formUnion(ids)
        }, badge: { badges += 1 }, delivered: { [stale, read.id, live.id, reminder.id] })
        let model = InboxModel(store: store, alerts: alerts)
        await model.becameActive()
        precondition(cleared == [read.id, stale] && badges == 1)
        precondition(model.entries.filter { !$0.read }.count == 3)
        await model.handle(.read, id: reminder.id)
        precondition(cleared.contains(reminder.id))
        await model.handle(.read, id: live.id)
        let kept = try await store.entry(live.id)
        precondition(kept?.saved == true && kept?.needsReply == true && kept?.read == true)
        precondition(cleared.contains(live.id) && badges == 3)
        let cutoff = Date()
        let newest = InboxEntry(source: .telegram, title: "Concurrent", subtitle: "", body: "",
                                date: cutoff.addingTimeInterval(1))
        try await store.insert(newest)
        try await store.setRead([live.id], to: false)
        let acknowledged = try await store.acknowledge(.telegram, through: cutoff)
        let remaining = try await store.load().filter { !$0.read }
        precondition(acknowledged.map(\.id) == [live.id] && Set(remaining.map(\.id)) == [later.id, unseen.id, newest.id])
        print("PASS  Explicit dismissal, scoped stale cleanup, read snoozes, per-app acknowledgement and concurrent arrivals")
    }

    static func checkRaces(in directory: URL) async throws {
        let store = InboxStore(directory: directory)
        let suite = "aw.inbox.races." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefix = Source.whatsapp.bundleID + "|AW2|Sample|AW2||AW2|"
        var retracted = [String]()
        var sent = [String]()
        var withdrawn = Set<UUID>()
        var newest: InboxEntry!
        // The app opens while the old banner is being posted. A newer arrival
        // during the delivery lookup must survive the same acknowledgement.
        try await Delivery.receive(prefix + "read", enabled: true, store: store,
                                   retract: { retracted.append($0) }) { banner in
            sent.append(banner.id)
            let cutoff = Date()
            newest = InboxEntry(source: .whatsapp, title: "New", subtitle: "", body: "",
                                date: cutoff.addingTimeInterval(1))
            try await Delivery.acknowledge(.whatsapp, through: cutoff, store: store, defaults: defaults,
                delivered: { try! await store.insert(newest); return [] },
                remove: { withdrawn = $0 })
        }
        precondition(retracted == sent && withdrawn == [Banner.entryID(sent[0])!])
        precondition(InboxHealth.lastClear(.whatsapp, defaults: defaults)?.count == 1)
        let survivor = try await store.entry(newest.id)
        precondition(survivor?.read == false)
        try await Delivery.acknowledge(.whatsapp, through: Date(), store: store, defaults: defaults,
            delivered: { [] }, remove: { precondition($0 == withdrawn) })
        precondition(InboxHealth.lastClear(.whatsapp, defaults: defaults)?.count == 0)
        // Late posts after a dismissal and after snoozing cannot resurrect the original.
        for op in ["dismiss", "snooze"] {
            try await Delivery.receive(prefix + op, enabled: true, store: store,
                                       retract: { retracted.append($0) }) { banner in
                sent.append(banner.id)
                let id = Banner.entryID(banner.id)!
                if op == "dismiss" { try await store.remove(id) }
                else { try await store.setSnooze(id, until: Date().addingTimeInterval(300)) }
            }
        }
        precondition(retracted == sent)
        let snoozed = try await store.entry(Banner.entryID(sent.last!)!)!
        precondition(snoozed.isSnoozed() && !retracted.contains(Banner(snoozed, reminder: true).id))
        try await Delivery.receive(prefix + "keep", enabled: true, store: store,
                                   retract: { _ in fatalError("Fresh notification withdrawn") }) { _ in }
        print("PASS  Interrupted live posts, dismissals, snoozes, later arrivals and accurate zero clears")
    }
}
