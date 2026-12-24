import Foundation

@main
struct ModelTests {
    enum CheckFailure: Error { case timeout }
    @MainActor static func until(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw CheckFailure.timeout
    }
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-view-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = InboxStore(directory: root)
        let model = InboxModel(store: store)
        let first = InboxEntry(source: .telegram, title: "Example", subtitle: "", body: "Hello")
        try await store.insert(first)
        model.refresh()
        try await until { model.entries == [first] }
        model.showSetup = true
        await model.follow(first.id)
        try await until { model.entries.first?.read == true && model.focus == first.id }
        precondition(!model.showSetup)
        model.focus = nil
        model.toggleSaved(model.entries[0])
        try await until { model.entries[0].saved }
        let saved = model.entries[0]
        model.dismiss(saved)
        try await until { model.entries.isEmpty }
        let later = InboxEntry(source: .instagram, title: "Test", subtitle: "", body: "Hi")
        try await store.insert(later)
        model.restore(saved)
        try await until { model.entries == [later, saved] }
        model.toggleRead(saved)
        try await until { model.entries.allSatisfy { !$0.read } }
        model.markRead([later])
        try await until { model.entries[0].read && !model.entries[1].read }
        model.dismiss(saved)
        await model.follow(saved.id)
        try await until { model.problem != nil }
        precondition(model.focus == nil && model.entries.count == 1)
        print("PASS  Banner focus, bookmarks, undo across arrivals, read state, dismissed alerts")
    }
}
