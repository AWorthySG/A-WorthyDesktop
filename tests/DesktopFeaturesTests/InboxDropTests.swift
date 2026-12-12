import AppKit
import Testing
@testable import DesktopFeatures

@MainActor @Test func inboxDragsOpenOnAppsButAreRefusedByBin() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let provider = NSItemProvider(item: Data() as NSData, typeIdentifier: InboxDrag.marker.rawValue)
    let bin = DockFileDrop.app(isBin: true) { _ in Issue.record("Unexpected Bin operation") }
    #expect(bin.handler(for: [provider], pasteboard: board) == nil)
    #expect(bin.handler(for: [], pasteboard: board) != nil)
    let files = [URL(fileURLWithPath: "/tmp/Example Notes.pdf")]
    var opened = [URL]()
    let app = DockFileDrop.app(isBin: false) { opened = $0 }
    app.handler(for: [provider], pasteboard: board)?(files)
    #expect(opened == files)
}

@MainActor @Test func inboxFolderDropsCopyEvenAfterPasteboardChanges() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent("Class", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let lesson = root.appendingPathComponent("Lesson.pdf")
    let notes = root.appendingPathComponent("Notes.txt")
    let existing = folder.appendingPathComponent("Lesson.pdf")
    try Data([1]).write(to: lesson)
    try Data([2]).write(to: notes)
    try Data([3]).write(to: existing)
    let tile = DockFileDrop.folder(folder, inboxOnly: true)
    #expect(tile.handler(for: [], pasteboard: board) == nil)
    board.setString("1", forType: InboxDrag.marker)
    let handle = try #require(tile.handler(for: [], pasteboard: board))
    board.clearContents()
    handle([lesson, notes])
    #expect(try Data(contentsOf: lesson) == Data([1]))
    #expect(try Data(contentsOf: notes) == Data([2]))
    #expect(try Data(contentsOf: existing) == Data([3]))
    #expect(try Data(contentsOf: folder.appendingPathComponent("Lesson 2.pdf")) == Data([1]))
    #expect(try Data(contentsOf: folder.appendingPathComponent("Notes.txt")) == Data([2]))
}
