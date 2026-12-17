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
        try check(try await nextWeek.load().isEmpty, "saved expiry and stale undo")
        try check(try fm.contentsOfDirectory(atPath: folder.path) == ["other.json"], "expiry on disk")
        print("PASS  Local backup exclusion, 64 concurrent arrivals, persistence, independent flags, undo, corruption and seven-day expiry")
    }
}
