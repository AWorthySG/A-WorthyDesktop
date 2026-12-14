import AppKit
import Foundation
import Testing
@testable import DesktopFeatures

private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    var telegram: URL { root.appending(path: "Telegram Desktop", directoryHint: .isDirectory) }
    var pictures: URL { root.appending(path: "Captures", directoryHint: .isDirectory) }
    var student: URL { root.appending(path: "Student", directoryHint: .isDirectory) }
    var file: URL { root.appendingPathComponent("Exam Questions.PDF") }

    init() throws {
        for folder in [telegram, pictures, student] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("exercise".utf8).write(to: file)
    }

    func clean() throws { try FileManager.default.removeItem(at: root) }
}

@Test func inboxFiltersBySourceAndTypeAndDeduplicates() throws {
    let f = try Fixture()
    defer { try? f.clean() }
    for url in [f.telegram.appendingPathComponent("Notes.docx"), f.pictures.appendingPathComponent("Screenshot test.png"),
                f.root.appendingPathComponent(".hidden"), f.root.appendingPathComponent("partial.crdownload")] {
        try Data().write(to: url)
    }
    try FileManager.default.createSymbolicLink(at: f.root.appendingPathComponent("Link"), withDestinationURL: f.file)
    let found = InboxFile.scan(downloads: f.root, screenshots: f.pictures, desktop: f.pictures)
    #expect(found.unavailable.isEmpty)
    let merged = InboxFile.merge(local: found.files, indexed: [.init(url: f.file, date: Date(), source: .documents)])
    #expect(merged.count == 3)
    #expect(merged.filter { $0.matches(.pdf, search: "ques EXAM") }.map(\.source) == [.downloads])
    #expect(merged.filter { $0.matches(.telegram, search: "") }.map(\.name) == ["Notes.docx"])
    #expect(merged.filter { $0.matches(.screenshots, search: "test") }.count == 1)
    #expect(merged.filter { $0.matches(.documents, search: "") }.count == 2)
}

@Test func inboxRenameIsReversibleAndNeverClobbers() throws {
    let f = try Fixture()
    defer { try? f.clean() }
    for name in ["../unsafe", "a/b", ":bad", ".hidden", "", "   ", "a\nb"] {
        #expect(throws: InboxChange.Failure.self) { try InboxChange.rename(f.file, stem: name) }
    }
    let first = try InboxChange.rename(f.file, stem: "New")
    #expect(first.destination.lastPathComponent == "New.PDF")
    try first.undo()
    #expect(try Data(contentsOf: f.file) == Data("exercise".utf8))
    let second = try InboxChange.rename(f.file, stem: "New")
    try Data("replacement".utf8).write(to: f.file)
    #expect(throws: InboxChange.Failure.self) { try second.undo() }
    #expect(throws: InboxChange.Failure.self) { try InboxChange.rename(f.file, stem: "New") }
    #expect(try Data(contentsOf: f.file) == Data("replacement".utf8))
}

@Test func inboxCopyPreservesSourceAndProtectsChanges() throws {
    let f = try Fixture()
    defer { try? f.clean() }
    let copy = try InboxChange.copy(f.file, to: f.student)
    #expect(try Data(contentsOf: f.file) == Data(contentsOf: copy.destination))
    #expect(throws: InboxChange.Failure.self) { try InboxChange.copy(f.file, to: f.student) }
    #expect(throws: InboxChange.Failure.self) { try InboxChange.copy(f.file, to: f.root) }
    try Data("edited after copy".utf8).write(to: copy.destination)
    #expect(throws: InboxChange.Failure.self) { try copy.undo() }
    #expect(try Data(contentsOf: copy.destination) == Data("edited after copy".utf8))
}

@MainActor @Test func inboxExportsIndividualFileURLsWithoutMovingOrReadingContents() throws {
    let f = try Fixture()
    defer { try? f.clean() }
    let second = f.root.appendingPathComponent("第 2 课 #1 — 50%.txt")
    try Data("notes".utf8).write(to: second)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let urls = [f.file, second]
    let items = try urls.map { url in try #require(InboxDrag.writer(for: url)) }
    #expect(board.writeObjects(items))
    let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    #expect(read == urls)
    #expect(board.pasteboardItems?.count == 2)
    #expect(board.pasteboardItems?.allSatisfy { $0.types.contains(InboxDrag.marker) } == true)
    #expect(try Data(contentsOf: f.file) == Data("exercise".utf8))
    #expect(try Data(contentsOf: second) == Data("notes".utf8))
}

@MainActor @Test func inboxWonTExportUnavailableFilesDirectoriesOrLinks() throws {
    let f = try Fixture()
    defer { try? f.clean() }
    let link = f.root.appendingPathComponent("Link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.file)
    #expect(InboxDrag.writer(for: link) == nil)
    #expect(InboxDrag.writer(for: f.student) == nil)
    try FileManager.default.removeItem(at: f.file)
    #expect(InboxDrag.writer(for: f.file) == nil)
}

@Test func inboxGivesThePreviewMoreRoomWithoutCrowdingFileNames() {
    for width: CGFloat in [810, 960, 1200, 1470] {
        let list = InboxLayout.listWidth(in: width)
        let detail = width - list - 1
        #expect(list >= 360)
        #expect(detail >= 395)
        #expect((0.55...0.57).contains(detail / width))
    }
}

@Test func inboxFitsPortraitPreviewsAndShorterDisplays() {
    let standard = InboxLayout.initialSize(available: NSSize(width: 1470, height: 892))
    #expect(standard == NSSize(width: 960, height: 680))
    let compact = InboxLayout.initialSize(available: NSSize(width: 880, height: 660))
    #expect(compact.width == 880)
    #expect(compact.height >= InboxLayout.minimumSize.height)
    #expect(compact.height <= 600)
    #expect(InboxLayout.initialSize(available: .zero) == InboxLayout.minimumSize)
}
