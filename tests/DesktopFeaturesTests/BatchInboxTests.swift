import Foundation
import Testing
@testable import DesktopFeatures

@Suite struct BatchInboxTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    private func item(_ path: String, _ tick: Int = 0, source: InboxFile.Filter = .downloads) -> InboxFile {
        InboxFile(url: root.appending(path: path, directoryHint: .notDirectory),
                  date: Date(timeIntervalSince1970: Double(tick)), source: source)
    }

    private func fixtures() throws -> [InboxFile] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let files = [item("Paper 1.pdf"), item("Paper 2.docx"), item("Notes")]
        for file in files { try Data(file.name.utf8).write(to: file.url) }
        return files
    }

    @Test func showsLatestRevisionAndFindsOlderVersionsWithoutCombiningPaperNumbers() throws {
        let latest = item("Paper 1_final v3.1.pdf", 10)
        let prior = item("Paper 1 (2).pdf", 8)
        let original = item("Paper 1.pdf", 6)
        let other = [item("Paper 2.pdf", 5), item("Paper 1.docx", 4), item("Class B/Paper 1.pdf", 3)]
        let files = [original, prior, latest] + other
        let listing = InboxListing(versions: files, filter: .all, search: "", expansion: .init())
        #expect(listing.subjectCount == 1)
        #expect(listing.fileCount == files.count)
        #expect(listing.rows.compactMap(\.file) == [latest] + other)
        let key = try #require(listing.rows.first?.groupKey)
        var opened = InboxListing.Expansion()
        opened.toggle(key)
        let expanded = InboxListing(versions: files, filter: .all, search: "(2)", expansion: opened)
        #expect(expanded.rows.compactMap(\.file) == [latest, prior, original])
    }

    @Test func groupsAcrossSubjectDatesButKeepsSubjectsSeparate() {
        let a = item("History/12 December 2026, Saturday/Worksheet rev 2.pdf", 12, source: .claudeOutputs)
        let b = item("History/2026-12-11/Worksheet.pdf", 11, source: .claudeOutputs)
        let c = item("English/2026-12-10/Worksheet.pdf", 10, source: .claudeOutputs)
        let listing = InboxListing(versions: [c,b,a], filter: .claudeOutputs, search: "", expansion: .init())
        #expect(listing.rows.compactMap(\.file) == [a,c])
        #expect(listing.fileCount == 3)
    }

    @Test func previewDoesNotWriteAndUndoRestoresAllNames() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let plan = try InboxBatch(files, action: .number("Lesson"))
        #expect(plan.entries.map { $0.destination.lastPathComponent } == ["Lesson 01.pdf", "Lesson 02.docx", "Lesson 03"])
        #expect(plan.entries.allSatisfy { !FileManager.default.fileExists(atPath: $0.destination.path) })
        let result = plan.apply()
        #expect(result.completed.count == 3)
        #expect(result.issue == nil)
        let undo = InboxBatch.Outcome.undo(result.completed)
        #expect(undo.completed.count == 3)
        for file in files { #expect(try Data(contentsOf: file.url) == Data(file.name.utf8)) }
    }

    @Test func neverOverwritesDestinationAddedSincePreview() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let plan = try InboxBatch(files, action: .suffix(" v2"))
        let last = try #require(plan.entries.last)
        try Data([12]).write(to: last.destination)
        let result = plan.apply()
        #expect(result.completed.isEmpty)
        #expect(result.issue != nil)
        #expect(try Data(contentsOf: last.destination) == Data([12]))
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
    }

    @Test func rejectsInvalidNamesFoldersSymlinksAndRepeatedSources() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let link = item("link")
        try FileManager.default.createSymbolicLink(at: link.url, withDestinationURL: files[0].url)
        #expect(throws: Error.self) { try InboxBatch(files, action: .prefix("../")) }
        #expect(throws: Error.self) { try InboxBatch(files, action: .copy(root)) }
        #expect(throws: Error.self) { try InboxBatch(files + [link], action: .number("New")) }
        #expect(throws: Error.self) { try InboxBatch(files + files, action: .number("Test")) }
    }

    @Test func editedFileStopsWholePlanBeforeFirstWrite() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let plan = try InboxBatch(files, action: .prefix("Term 1 "))
        try Data([12,34,56]).write(to: files[2].url)
        #expect(plan.apply().completed.isEmpty)
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
    }

    @Test func copiesToSelectedFolderAndDetectsDuplicateTargetNames() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let folder = root.appending(path: "Class", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plan = try InboxBatch(files, action: .copy(folder))
        let result = plan.apply()
        #expect(result.completed.count == 3)
        for source in files {
            let target = folder.appending(path: source.name)
            #expect(try Data(contentsOf: target) == Data(contentsOf: source.url))
        }
        #expect(throws: Error.self) { try InboxBatch(files, action: .copy(folder)) }
        let other = root.appending(path: "Other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        #expect(throws: Error.self) { try InboxBatch(files + [item("Class/Paper 1.pdf")], action: .copy(other)) }
    }

    @Test func replacingTheDestinationDirectoryDisablesAnOldPreview() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let folder = root.appending(path: "Class", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plan = try InboxBatch(files, action: .copy(folder))
        try FileManager.default.moveItem(at: folder, to: root.appending(path: "OldClass", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(plan.apply().completed.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func groupedUndoProtectsEditedFilesAndReportsTheCompletedPart() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures()
        let plan = try InboxBatch(files, action: .suffix(" v3"))
        let applied = plan.apply()
        try Data("edit".utf8).write(to: plan.entries[1].destination)
        let outcome = InboxBatch.Outcome.undo(applied.completed)
        #expect(outcome.completed.map(\.source) == [files[2].url])
        #expect(outcome.issue != nil)
        #expect(try Data(contentsOf: plan.entries[1].destination) == Data("edit".utf8))
        #expect(!FileManager.default.fileExists(atPath: files[1].url.path))
    }
}
