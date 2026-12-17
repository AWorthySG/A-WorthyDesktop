// Compile with Inbox/InboxCore.swift as a separate command-line executable.
// All receipts are synthetic, in a unique temporary directory.
import Foundation

@main
struct CoreTests {
    struct Failure: Error {
        let test: String
        let line: Int
    }

    static func check(_ passed: Bool, _ test: String, line: Int = #line) throws {
        if !passed { throw Failure(test: test, line: line) }
    }

    static func main() async throws {
        try checkPackets()
        try await checkStore()
        try await checkModes()
        try await checkSnooze()
        try await checkDuplicates()
        try checkCategories()
        try await checkUpgradeAndReplies()
        try await checkSessionsAndMutes()
    }

    static func checkPackets() throws {
        let routes: [(Source, String, String)] = [
            (.whatsapp, "net.whatsapp.WhatsApp", "shortcuts://run-shortcut?name=AW%20WhatsApp"),
            (.telegram, "ph.telegra.Telegraph", "shortcuts://run-shortcut?name=AW%20Telegram"),
            (.messages, "com.apple.MobileSMS", "shortcuts://run-shortcut?name=AW%20Messages"),
            (.mail, "com.apple.mobilemail", "shortcuts://run-shortcut?name=AW%20Mail"),
            (.facebook, "com.facebook.Facebook", "https://www.facebook.com/"),
            (.instagram, "com.burbn.instagram", "https://www.instagram.com/"),
            (.chatgpt, "com.openai.chat", "shortcuts://run-shortcut?name=AW%20ChatGPT"),
            (.claude, "com.anthropic.claude", "shortcuts://run-shortcut?name=AW%20Claude"),
            (.rednote, "com.xingin.discover", "xhsdiscover://home")
        ]
        try check(Set(routes.map { $0.0 }) == Set(Source.allCases), "source coverage")
        for (source, id, url) in routes {
            let packet = [" \u{200B}" + id.uppercased() + "\u{2069} ", " Sender\n", "Group",
                          "\u{202E}Hi\tthere!\u{0000}  |AW2| more ☕️"].joined(separator: "|AW2|")
            let entry = try InboxEntry.parse(packet)
            try check(entry.source == source && source.bundleID == id, "identifier")
            try check(entry.source.openURL.absoluteString == url, "fixed launch destination")
            try check(entry.title == "Sender" && entry.subtitle == "Group", "title and subtitle")
            try check(entry.body == "Hi there! |AW2| more ☕️", "strip controls and preserve body")
            try check(!entry.read && !entry.saved, "receipt flags")
            let empty = try InboxEntry.parse(id + "|AW2||AW2||AW2|")
            try check(empty.title.isEmpty && empty.subtitle.isEmpty && empty.body.isEmpty, "empty fields")
        }
        let note = try InboxEntry.parse("com.xingin.discover|AW2|小红书|AW2||AW2|有人收藏了你的笔记 💗")
        try check(note.source == .rednote && note.title == "小红书" &&
                  note.subtitle.isEmpty && note.body == "有人收藏了你的笔记 💗", "Rednote Chinese preview")
        let long = String(repeating: "💬", count: 242)
        let truncated = try InboxEntry.parse(["com.openai.chat", long, long, long].joined(separator: "|AW2|"))
        for (field, size) in [(truncated.title, 96), (truncated.subtitle, 120), (truncated.body, 240)] {
            try check(field == String(long.prefix(size - 1)) + "…", "Unicode scalar limit")
        }
        let exact = String(repeating: "🤍", count: 96)
        let preserved = try InboxEntry.parse("com.apple.mobilemail|AW2|" + exact + "|AW2||AW2|")
        try check(preserved.title == exact, "exact limit")

        for packet in ["", "com.openai.chat", "com.openai.chat|AW2|title|AW2|subtitle",
                       "|AW2|com.openai.chat|AW2||AW2|private",
                       "com.apple.mobilecal|AW2||AW2||AW2|private",
                       "com.xingin.discover.other|AW2||AW2||AW2|private",
                       "ChatGPT|AW2||AW2||AW2|private",
                       "com.openai.chat.example|AW2||AW2||AW2|private",
                       "com.openai.\u{200B}chat|AW2||AW2||AW2|private",
                       "unknown|AW2|net.whatsapp.WhatsApp|AW2||AW2|private"] {
            do {
                _ = try InboxEntry.parse(packet)
                throw Failure(test: "rejected packet accepted", line: #line)
            } catch let error as InboxEntry.PacketError {
                try check(!error.localizedDescription.contains("private"), "error privacy")
            }
        }
        print("PASS  All \(routes.count) identifiers and routes, empty fields, Unicode, limits, rejection and privacy")
    }

    static func checkStore() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        let base = Date(timeIntervalSinceReferenceDate: 820_000_123.5)
        let store = InboxStore(directory: folder, now: { base })
        try check(try await store.load().isEmpty, "empty on first run")
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        try check(values.isExcludedFromBackup == true, "exclude previews from backup")

        let records = (0..<64).map { index in
            InboxEntry(source: Source.allCases[index % Source.allCases.count], title: "Example", subtitle: "",
                       body: "Sample text", date: base.addingTimeInterval(Double(-index)))
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for record in records.reversed() { group.addTask { try await store.insert(record) } }
            try await group.waitForAll()
        }
        try check(try await store.load() == records, "concurrent arrivals and newest first")
        let first = records[0]
        let ids: Set<UUID> = [first.id, records[1].id]
        async let mark: Void = store.setRead(ids, to: true)
        async let save: Void = store.setSaved(first.id, to: true)
        _ = try await (mark, save)
        try await store.insert(first)
        let reopened = InboxStore(directory: folder, now: { base })
        let updated = try await reopened.load()
        try check(updated.count == records.count, "idempotent insert")
        try check(Set(updated.filter(\.read).map(\.id)) == ids, "mark read by ID")
        try check(updated.filter(\.saved).map(\.id) == [first.id], "saved and read flags persist")
        try await reopened.setRead(ids, to: false)
        try check(try await reopened.load().first?.saved == true, "independent flags")
        try await reopened.setSaved(first.id, to: false)
        try check(try await reopened.load() == records, "unread and unsave")
        try await reopened.remove(first.id)
        try await reopened.setRead([first.id], to: true)
        try check(try await reopened.load() == Array(records.dropFirst()), "stale edits after dismissal")
        try await reopened.insert(first)
        try check(try await reopened.load() == records, "undo dismissal")

        // Preserve unrelated files and isolate a damaged record without leaking its contents.
        let marker = folder.appending(path: "other.json")
        let broken = folder.appending(path: "\(base.timeIntervalSinceReferenceDate)_\(UUID().uuidString).json")
        try Data("independent".utf8).write(to: marker)
        try Data("{".utf8).write(to: broken)
        try check(try await reopened.load() == records, "unreadable receipt isolation")
        try await reopened.setSaved(first.id, to: true)
        let justBefore = InboxStore(directory: folder, now: { base.addingTimeInterval(604_799.5) })
        let remaining = try await justBefore.load()
        try check(remaining.count == 1 && remaining.first?.saved == true, "expiry cutoff")
        let nextWeek = InboxStore(directory: folder, now: { base.addingTimeInterval(604_800) })
        try await nextWeek.insert(first)
        try check(try await nextWeek.load() == remaining, "saved preview survives seven-day expiry")
        let later = InboxStore(directory: folder, now: { base.addingTimeInterval(90 * 86_400) })
        try check(try await later.load() == remaining, "saved stays until unsaved")
        try await later.setSaved(first.id, to: false)
        try await later.insert(first)
        try check(try await later.load().isEmpty, "expired unsave and stale undo")
        try check(try fm.contentsOfDirectory(atPath: folder.path) == ["other.json"], "expiry on disk")
        print("PASS  Backup exclusion, 64 concurrent arrivals, permanent bookmarks, undo, corruption and regular expiry")
    }

    static func checkModes() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        let store = InboxStore(directory: folder)
        try check(try await store.preferences().mode == .all, "all alerts on upgrade")
        let allowed: [InboxMode: Set<Source>] = [
            .all: Set(Source.allCases),
            .teaching: [.whatsapp, .messages, .telegram, .mail],
            .development: [.chatgpt, .claude, .telegram],
            .administration: [.mail, .messages, .whatsapp],
            .personal: [.whatsapp, .telegram, .messages, .instagram, .facebook, .rednote]
        ]
        for mode in InboxMode.allCases {
            try check(Set(Source.allCases.filter(mode.allows)) == allowed[mode], "profile policy")
        }

        let chat = InboxEntry(source: .whatsapp, title: "Study group", subtitle: "", body: "Hello")
        let next = InboxEntry(source: .whatsapp, title: " STUDY   group ", subtitle: "Sender", body: "Hi")
        let elsewhere = InboxEntry(source: .messages, title: chat.title, subtitle: "", body: "Hello")
        let empty = InboxEntry(source: .messages, title: "", subtitle: "", body: "Hello")
        let unknown = InboxEntry(source: .messages, title: "", subtitle: "", body: "Hello")
        try check(empty.conversationKey != unknown.conversationKey && !empty.canVIP, "anonymous alerts separate")
        try check(chat.conversationKey == next.conversationKey && chat.conversationKey != elsewhere.conversationKey,
                  "matching title scoped to source")
        try check(!chat.conversationKey.contains(chat.body), "message privacy")
        try await store.setMode(.development)
        try check(try await store.accept(chat)?.allows(chat) == false, "held through mode")
        try check(try await store.entry(chat.id) == chat, "held preview retained")
        try await store.toggleVIP(empty)
        try await store.toggleVIP(chat)
        let reopened = InboxStore(directory: folder)
        let prefs = try await reopened.preferences()
        try check(prefs.mode == .development && prefs.vipKeys.count == 1, "preferences retained")
        try check(prefs.isVIP(next) && !prefs.isVIP(elsewhere) && !prefs.allows(elsewhere), "VIP scope")
        try check(try await reopened.accept(next)?.allows(next) == true, "VIP bypass on import")
        let label = InboxPreferences.vipLabel(chat.conversationKey)
        try check(label.contains(chat.source.name) && label.lowercased().contains("study group"), "readable label")
        try await reopened.toggleVIP(next)
        try check(try await reopened.preferences().vipKeys.isEmpty, "VIP toggle off")
        try await reopened.toggleVIP(chat)
        try await reopened.remove(chat.id)
        try await reopened.removeVIP(chat.conversationKey)
        try check(try await reopened.preferences().vipKeys.isEmpty, "remove VIP after dismissal")
        print("PASS  Four profiles, conversation identity, VIP overrides and held previews")
    }

    static func checkSnooze() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let id = UUID()
        let date = now.addingTimeInterval(-604_790)
        let stamp = date.timeIntervalSinceReferenceDate
        let legacy: [String: Any] = [
            "id": id.uuidString, "source": "mail", "title": "Office", "subtitle": "",
            "body": "A sample", "date": stamp, "read": false, "saved": true
        ]
        try JSONSerialization.data(withJSONObject: legacy)
            .write(to: folder.appending(path: "\(stamp)_\(id.uuidString).json"))
        let store = InboxStore(directory: folder, now: { now })
        try check(try await store.unreadCount() == 1, "v1 receipt counted after upgrade")
        let migrated = try await store.entry(id)
        try check(migrated?.saved == true && migrated?.snoozedUntil == nil, "v1 saved and optional defaults")
        let item = InboxEntry(source: .telegram, title: "Group", subtitle: "", body: "Test", date: date)
        try await store.insert(item)
        let wake = now.addingTimeInterval(3_600)
        try await store.setSnooze(item.id, until: wake)
        try check(try await store.unreadCount() == 2, "snoozes included in badge")
        try await store.setRead([item.id], to: true)
        try check(try await store.unreadCount() == 1, "marked read updates badge")
        try await store.setRead([item.id], to: false)
        try await store.setSnooze(item.id, until: nil)
        try check(try await store.entry(item.id)?.snoozedUntil == nil, "cancel snooze")
        try await store.setSnooze(item.id, until: wake)
        let afterExpiry = InboxStore(directory: folder, now: { wake.addingTimeInterval(-1) })
        let sleepy = try await afterExpiry.entry(item.id)
        try check(sleepy?.isSnoozed(at: wake.addingTimeInterval(-1)) == true, "kept across expiry")
        try check(sleepy?.isSnoozed(at: wake) == false, "due date inclusive")
        let due = InboxStore(directory: folder, now: { wake })
        try check(try await due.entry(item.id) != nil, "tap still resolves receipt at due time")
        let later = InboxStore(directory: folder, now: { wake.addingTimeInterval(86_400) })
        try check(try await later.unreadCount() == 1, "ordinary snooze expires after grace")
        try check(try await later.entry(id)?.saved == true, "saved v1 survives")
        try await later.remove(id)
        try check(try await later.unreadCount() == 0, "dismiss removes from badge")
        print("PASS  v1 migration, snooze and cancel, wake across expiry, unread count and direct lookup")
    }

    static func checkDuplicates() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        let base = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let store = InboxStore(directory: folder, now: { base })
        let attempts = try await withThrowingTaskGroup(of: Bool.self) { tasks in
            for _ in 0..<64 {
                tasks.addTask {
                    let entry = InboxEntry(source: .mail, title: "Office", subtitle: "Notice", body: "Hello", date: base)
                    return try await store.accept(entry) != nil
                }
            }
            var accepted = 0
            for try await result in tasks where result { accepted += 1 }
            return accepted
        }
        try check(attempts == 1, "atomic admission once per packet")
        try check(try await store.unreadCount() == 1, "retries do not inflate badge")
        let delayed = InboxStore(directory: folder, now: { base.addingTimeInterval(7) })
        let retry = InboxEntry(source: .mail, title: "Office", subtitle: "Notice", body: "Hello",
                               date: base.addingTimeInterval(7))
        try check(try await delayed.accept(retry) == nil, "cold restart still suppresses retry")
        let repeatItem = InboxEntry(source: .mail, title: "Office", subtitle: "Notice", body: "Hello",
                                    date: base.addingTimeInterval(8))
        try check(try await delayed.accept(repeatItem) != nil, "new message at eight seconds")
        let prefix = String(repeating: "😀", count: 245)
        for (source, title, subtitle, body) in [
            (Source.telegram, "Office", "Notice", "Hello"),
            (.mail, "Other", "Notice", "Hello"),
            (.mail, "Office", "Important", "Hello"),
            (.mail, "Office", "Notice", "Hello!"),
            (.mail, "Office", "Notice", prefix + "a"),
            (.mail, "Office", "Notice", prefix + "b")
        ] {
            let entry = InboxEntry(source: source, title: title, subtitle: subtitle, body: body,
                                   date: base.addingTimeInterval(8))
            try check(try await delayed.accept(entry) != nil, "distinct packets even when clipped")
        }
        try check(try await delayed.load().count == 8, "stored once each")
        print("PASS  64 concurrent duplicate packets, short retry window, cold restart and clipped previews")
    }

    static func checkCategories() throws {
        var prefs = InboxPreferences()
        let fixtures: [(Source, String, InboxCategory)] = [
            (.mail, "December invoice", .administration),
            (.whatsapp, "Assignment due on Friday", .teaching),
            (.messages, "明天几点上课？", .teaching),
            (.mail, "GitHub pull request", .development),
            (.instagram, "Someone liked your photo", .social),
            (.rednote, "有人收藏了你的笔记", .social),
            (.claude, "New result", .development),
            (.mail, "Holiday SALE!", .promotions),
            (.telegram, "优惠券", .promotions),
            (.mail, "Wholesale classics", .other),
            (.whatsapp, "Family dinner with Mum", .other)
        ]
        for (source, body, category) in fixtures {
            let entry = InboxEntry(source: source, title: "Test", subtitle: "", body: body)
            try check(prefs.category(for: entry) == category, "local classification of " + body)
        }

        let order: [InboxCategory] = [.family, .teaching, .administration, .development, .social, .other, .promotions]
        try check(Set(order) == Set(InboxCategory.allCases), "all categories represented")
        var entries = [InboxEntry]()
        for category in order {
            let entry = InboxEntry(source: .whatsapp, title: category.label, subtitle: "", body: "Holiday SALE!")
            prefs.categoryRules[entry.conversationKey] = category
            try check(prefs.category(for: entry) == category, "user category overrides keywords")
            entries.append(entry)
        }
        let vip = InboxEntry(source: .whatsapp, title: "Example", subtitle: "", body: "Promotion")
        prefs.vipKeys.insert(vip.conversationKey)
        entries.insert(vip, at: 0)
        let ranks = entries.map { prefs.priority(for: $0) }
        try check(zip(ranks, ranks.dropFirst()).allSatisfy { $0 > $1 }, "VIP first and promotions last")
        print("PASS  Local categories, explicit family rules, user overrides and VIP ordering")
    }

    static func checkUpgradeAndReplies() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let sourceID = UUID()
        let old: [String: Any] = [
            "id": sourceID.uuidString, "source": "mail", "title": "Study group", "subtitle": "",
            "body": "Sample", "read": false, "saved": false, "date": now.timeIntervalSinceReferenceDate,
            "snoozedUntil": now.addingTimeInterval(60).timeIntervalSinceReferenceDate
        ]
        let oldPrefs: [String: Any] = ["mode": "personal", "vipKeys": ["mail:title:study group"]]
        try JSONSerialization.data(withJSONObject: old)
            .write(to: folder.appending(path: "\(now.timeIntervalSinceReferenceDate)_\(sourceID.uuidString).json"))
        try JSONSerialization.data(withJSONObject: oldPrefs)
            .write(to: folder.appending(path: "preferences.json"))
        let store = InboxStore(directory: folder, now: { now })
        let upgraded = try await store.preferences()
        let oldEntry = try await store.entry(sourceID)
        try check(oldEntry?.needsReply == false && oldEntry?.isSnoozed(at: now) == true, "v2 entry migration")
        try check(upgraded == InboxPreferences(mode: .personal, vipKeys: ["mail:title:study group"]),
                  "migration keeps mode and VIP with new settings defaulted")
        try check(try await store.unreadBySource() == [.mail: 1], "cold badge breakdown")
        try await store.setNeedsReply(sourceID, to: true)
        try check(try await store.replyCount() == 1, "new reply flag counted")
        let chat = InboxEntry(source: .telegram, title: "Example", subtitle: "", body: "Hi", date: now)
        let notice = InboxEntry(source: .mail, title: "Elsewhere", subtitle: "", body: "Hi", date: now)
        _ = try await store.accept(chat)
        try await store.insert(notice)
        try check(try await store.unreadBySource() == [.telegram: 1, .mail: 2], "per-app incremental insert")
        try await store.setRead([sourceID], to: true)
        try await store.remove(chat.id)
        try check(try await store.unreadBySource() == [.mail: 1], "read and dismiss decrement only affected source")
        try await store.setSaved(notice.id, to: true)
        try await store.setNeedsReply(notice.id, to: true)
        let later = InboxStore(directory: folder, now: { now.addingTimeInterval(90 * 86_400) })
        try check(try await later.replyCount() == 2, "cold reply count includes read and saved entries")
        try check(try await later.entry(sourceID)?.needsReply == true, "unresolved receipt persists across expiry")
        try await later.setNeedsReply(sourceID, to: false)
        try check(try await later.entry(sourceID) == nil, "resolved receipt follows normal expiry")
        try await later.setNeedsReply(notice.id, to: false)
        try check(try await later.entry(notice.id)?.saved == true, "resolved bookmark still saved")
        try check(try await later.replyCount() == 0, "resolved items leave reply count")
        try check(try await later.unreadBySource() == [.mail: 1], "cold recount after resolving")
        print("PASS  v2 receipt and preference migration, per-app counts and independent reply retention")
    }

    static func checkSessionsAndMutes() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        let start = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let end = start.addingTimeInterval(60 * 60)
        let store = InboxStore(directory: folder, now: { start })
        let chat = InboxEntry(source: .telegram, title: "Study group", subtitle: "", body: "Hello", date: start)
        let vip = InboxEntry(source: .mail, title: "Office", subtitle: "", body: "Sale", date: start)
        let promo = InboxEntry(source: .telegram, title: "Shop", subtitle: "", body: "Coupon", date: start)
        try await store.setMode(.development)
        try await store.toggleVIP(vip)
        async let session: Void = store.editPreferences {
            $0.teachingStarted = start
            $0.teachingUntil = end
            $0.categoryRules[chat.conversationKey] = .family
            $0.morningBrief = true
        }
        async let preferences: Void = store.editPreferences {
            $0.promotionsMutedUntil = end.addingTimeInterval(60)
            $0.eveningBrief = true
            $0.privacy = true
        }
        _ = try await (session, preferences)
        let earlyEnd = start.addingTimeInterval(120)
        let reopened = InboxStore(directory: folder, now: { earlyEnd })
        let prefs = try await reopened.preferences()
        try check(prefs.morningBrief && prefs.eveningBrief && prefs.privacy && prefs.category(for: chat) == .family,
                  "independent settings edits persist")
        try check(prefs.effectiveMode(at: start.addingTimeInterval(-1)) == .development, "session has not begun")
        try check(prefs.effectiveMode(at: start) == .teaching && !prefs.allows(chat, at: start),
                  "timed class holds ordinary alerts")
        try check(prefs.isVIP(vip) && prefs.allows(vip, at: start) && !prefs.isMuted(vip, at: start),
                  "VIP bypasses class, app profile and promotions mute")
        try check(prefs.effectiveMode(at: end) == .development && prefs.allows(chat, at: end),
                  "previous mode automatically resumes")
        try check(prefs.isMuted(promo, at: end) && !prefs.allows(promo, at: end), "promo mute survives class")
        try check(prefs.allows(promo, at: end.addingTimeInterval(60)), "promo mute expires")
        try await reopened.editPreferences { $0.mutes[vip.conversationKey] = end }
        let muted = try await reopened.preferences()
        try check(!muted.allows(vip, at: start) && muted.allows(vip, at: end), "explicit mute wins until expiry")
        try await reopened.setMode(.teaching)
        let manual = try await reopened.preferences()
        try check(manual.teachingStarted == start && manual.teachingUntil == earlyEnd && manual.allows(chat, at: earlyEnd),
                  "manual mode ends class while preserving its elapsed interval")
        try check(!manual.allows(vip, at: earlyEnd), "manual mode leaves explicit mutes untouched")
        try await reopened.setMode(.personal)
        try check(try await reopened.preferences().teachingUntil == earlyEnd, "completed recap remains available")
        for date in [start.addingTimeInterval(-1), start, earlyEnd, earlyEnd.addingTimeInterval(1)] {
            try await reopened.insert(InboxEntry(source: .mail, title: "Test", subtitle: "", body: "Body", date: date))
        }
        try check(try await reopened.sessionCount(from: start, through: earlyEnd) == 2, "both recap boundaries included")
        try check(try await reopened.sessionCount(from: earlyEnd, through: start) == 0, "invalid interval")
        let cold = InboxStore(directory: folder, now: { earlyEnd })
        try check(try await cold.sessionCount(from: start, through: earlyEnd) == 2, "cold session count")
        print("PASS  Atomic preference edits, timed class, mode restoration, mutes and VIP precedence")
    }
}
