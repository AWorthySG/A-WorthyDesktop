// End-to-end model checks with synthetic data. No live notifications, keychain or device access.
import Foundation
import UserNotifications

@MainActor
@main
struct UpgradeTests {
    struct Timeout: Error { let line: Int }

    static func waitFor(line: Int = #line, _ complete: () -> Bool) async throws {
        for _ in 0..<300 {
            if complete() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Timeout(line: line)
    }

    static func main() async throws {
        try checkSummaries()
        try await checkConversation()
        try await checkRouting()
        let viewed = InboxEntry(source: .telegram, title: "Viewed", subtitle: "", body: "", read: true)
        let incoming = InboxEntry(source: .telegram, title: "New", subtitle: "", body: "")
        let search = AlertSearch()
        let rows = [viewed, incoming]
        let visible = search.results(in: rows, filter: .unread, prefs: InboxPreferences(), now: Date(), expanded: viewed.id)
        precondition(visible == rows)
        precondition(search.results(in: rows, filter: .unread, prefs: InboxPreferences(), now: Date()) == [incoming])
        print("PASS  Expanded previews remain visible in Unread until collapsed")
    }

    static func checkSummaries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
        func sample(_ seconds: Double, _ source: Source) -> InboxEntry {
            InboxEntry(source: source, title: "Private sender", subtitle: "", body: "Private body",
                       date: midnight.addingTimeInterval(seconds))
        }
        let before = sample(-500, .instagram)
        let start = sample(-300, .mail)
        let today = sample(0, .claude)
        let after = sample(280, .facebook)
        let future = sample(500, .rednote)
        let entries = [future, after, today, start, before]
        let now = midnight.addingTimeInterval(400)
        var prefs = InboxPreferences()
        prefs.categoryRules[start.conversationKey] = .family
        let empty = BriefingSnapshot(entries: entries, preferences: prefs, lesson: true, now: now, calendar: calendar)
        precondition(empty.entries.isEmpty)
        prefs.teachingStarted = start.date
        prefs.teachingUntil = midnight.addingTimeInterval(200)
        let lesson = BriefingSnapshot(entries: entries, preferences: prefs, lesson: true, now: now, calendar: calendar)
        let day = BriefingSnapshot(entries: entries, preferences: prefs, lesson: false, now: now, calendar: calendar)
        precondition(lesson.entries == [today, start] && lesson.categories == [.family: 1, .development: 1])
        precondition(day.entries == [after, today] && day.categories == [.social: 1, .development: 1])
        let counts = CountSnapshot(["mail": 3, "telegram": 2, "rednote": -1, "messages": 0,
                                    start.conversationKey: 9, today.body: 8], now: now)
        precondition(counts.counts == ["mail": 3, "telegram": 2] && counts.total == 5)
        precondition(Set(CountSnapshot.sources) == Set(Source.allCases.map(\.rawValue)))
        let data = try JSONEncoder().encode(counts)
        let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        precondition(payload?.count == 2 && payload?["updated"] != nil && payload?["counts"] != nil)
        precondition(!String(decoding: data, as: UTF8.self).localizedCaseInsensitiveContains("private"))
        let reopened = try JSONDecoder().decode(CountSnapshot.self, from: data)
        precondition(counts == reopened)
        print("PASS  Cross-midnight class recap, daily boundaries and count-only widget payload")
    }

    static func checkConversation() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent("conversation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InboxStore(directory: folder)
        let first = InboxEntry(source: .messages, title: "Study group", subtitle: "", body: "One")
        let second = InboxEntry(source: .messages, title: first.title, subtitle: "Example", body: "Two")
        let old = InboxEntry(source: .messages, title: first.title, subtitle: "", body: "Read", read: true)
        let other = InboxEntry(source: .telegram, title: first.title, subtitle: "", body: "Unrelated")
        for item in [first, second, old, other] { try await store.insert(item) }

        var removed = Set<UUID>()
        var badges = 0
        let alerts = InboxAlerts(schedule: { _, _ in throw DeliveryIssue.scheduling },
                                 remove: { ids, _ in removed.formUnion(ids) }, badge: { badges += 1 })
        let model = InboxModel(store: store, alerts: alerts)
        model.refresh()
        try await waitFor { model.entries.count == 4 }
        model.setCategory(.family, for: first)
        model.toggleReply(first)
        try await waitFor {
            model.preferences.category(for: second) == .family &&
            model.entries.contains { $0.id == first.id && $0.needsReply }
        }
        precondition(model.preferences.category(for: other) != .family)
        model.markConversationRead(second)
        try await waitFor { model.undoReadCount == 2 && model.entries.filter(\.read).count == 3 }
        precondition(removed == [first.id, second.id])
        let followUp = InboxEntry(source: .messages, title: first.title, subtitle: "", body: "Three")
        try await store.insert(followUp)
        model.refresh()
        try await waitFor { model.entries.count == 5 }
        model.undoConversation()
        try await waitFor { model.undoReadCount == 0 && model.entries.filter(\.read).map(\.id) == [old.id] }
        let breakdown = try await store.unreadBySource()
        let counts = CountSnapshot(Dictionary(uniqueKeysWithValues: breakdown.map { ($0.key.rawValue, $0.value) }))
        precondition(counts.counts == ["messages": 3, "telegram": 1] && counts.total == 4)
        let flagged = model.entries.first { $0.id == first.id }!
        precondition(flagged.needsReply && !flagged.read)
        model.toggleReply(flagged)
        model.clearCategory(first.conversationKey)
        try await waitFor { !model.entries.contains(where: \.needsReply) && model.preferences.categoryRules.isEmpty }
        precondition(model.problem == nil && badges > 0)
        print("PASS  Category rules, reply flag, scoped conversation read, undo after arrival and app counts")
    }

    static func checkRouting() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent("routing-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InboxStore(directory: folder)
        let alerts = InboxAlerts(schedule: { _, _ in throw DeliveryIssue.scheduling },
                                 remove: { _, _ in }, badge: {})
        let model = InboxModel(store: store, alerts: alerts)
        var posted = [Banner]()
        var outcomes = [InboxHealth.Outcome]()
        func send(_ title: String, _ body: String) async throws {
            let packet = [Source.telegram.bundleID, title, "Sensitive heading", body].joined(separator: "|AW2|")
            try await Delivery.receive(packet, enabled: true, store: store,
                                       record: { _, _, event in outcomes.append(event) },
                                       post: { posted.append($0) })
        }
        model.setMode(.development)
        model.setPrivacy(true)
        model.setBrief(morning: true, enabled: true)
        model.setBrief(morning: false, enabled: true)
        try await waitFor {
            let p = model.preferences
            return p.mode == .development && p.privacy && p.morningBrief && p.eveningBrief
        }
        let title = "Sensitive sender"
        try await send(title, "Sensitive message")
        precondition(posted.count == 1)
        let request = posted[0].request(artworkDirectory: nil)
        let content = request.content
        precondition(content.title.contains(Source.telegram.name))
        for field in [content.title, content.subtitle, content.body, request.identifier, content.threadIdentifier] {
            precondition(!field.localizedCaseInsensitiveContains("sensitive"))
        }
        precondition(content.userInfo.isEmpty)
        let original = try await store.load()[0]
        precondition(original.body == "Sensitive message" && original.title == title)
        precondition(Banner.entryID(request.identifier) == original.id)

        model.toggleVIP(original)
        model.startTeaching(minutes: 60)
        try await waitFor { model.preferences.isTeaching() && model.preferences.isVIP(original) }
        try await send("Non-VIP", "Ordinary lesson update")
        precondition(outcomes.last == .held && posted.count == 1)
        try await send(title, "VIP during class")
        precondition(outcomes.last == .requested && posted.count == 2)
        model.mute(original, until: Date().addingTimeInterval(600))
        try await waitFor { model.preferences.isMuted(original) }
        try await send(title, "Explicit mute")
        precondition(outcomes.last == .held && posted.count == 2)
        model.clearMute(original.conversationKey)
        model.endTeaching()
        try await waitFor { !model.preferences.isTeaching() && !model.preferences.isMuted(original) }
        precondition(model.preferences.effectiveMode() == .development)
        let recap = BriefingSnapshot(entries: try await store.load(), preferences: model.preferences,
                                     lesson: true, now: Date())
        precondition(recap.entries.count == 3)
        model.mutePromotions(until: Date().addingTimeInterval(600))
        try await waitFor { model.preferences.promotionsMutedUntil != nil }
        try await send("Shop", "Sale")
        precondition(outcomes.last == .held && posted.count == 2)
        model.mutePromotions(until: nil)
        model.setPrivacy(false)
        model.setBrief(morning: false, enabled: false)
        try await waitFor {
            let p = model.preferences
            return p.promotionsMutedUntil == nil && !p.privacy && !p.eveningBrief && p.morningBrief
        }
        try await send("Shop", "Sale ends today")
        precondition(outcomes.last == .requested && posted.count == 3 && posted.last?.body == "Sale ends today")
        let receipts = try await store.load()
        precondition(receipts.count == 6 && model.problem == nil)
        print("PASS  Private banners, held receipts, VIP class timing and recap, explicit mute and briefs")
    }
}
