import Foundation
import Testing
@testable import DesktopFeatures

@Suite struct InboxOrganiserTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    func item(_ name: String, _ source: InboxFile.Filter = .downloads, date: Date = Date()) -> InboxFile {
        InboxFile(url: root.appending(path: name, directoryHint: .notDirectory), date: date, source: source)
    }

    @Test func filingRanksNamesAndRefusesAmbiguity() {
        let econ = root.appending(path: "H2 Economics", directoryHint: .isDirectory)
        let chem = root.appending(path: "Chemistry", directoryHint: .isDirectory)
        let other = root.appending(path: "Economics", directoryHint: .isDirectory)
        let choices = [chem, other, econ, econ]
        #expect(InboxFiling.suggestion(for: item("H2_Econs HW.pdf"), destinations: choices) == econ)
        #expect(InboxFiling.suggestion(for: item("chem-revision.docx"), destinations: choices) == chem)
        #expect(InboxFiling.suggestion(for: item("Econ.docx"), destinations: choices) == nil)
        #expect(InboxFiling.suggestion(for: item("untitled.pdf"), destinations: choices) == nil)
        #expect(InboxFiling.suggestion(for: item("Chemistry/Chem.pdf"), destinations: choices) == nil)
    }

    @Test func shelfUsesURLsAndTracksRenamesWithoutCreatingCopies() {
        var collection = InboxCollection()
        let a = item("A.pdf")
        let b = item("B.pdf")
        collection.add([a, a, b])
        #expect(collection.files.map(\.url) == [a.url, b.url])
        collection.replace(a.url, with: item("New.pdf").url)
        collection.remove([b])
        #expect(collection.files.map(\.name) == ["New.pdf"])
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test @MainActor func folderPinsPersistButShelfDoesNotAndPinRenameUndoWorks() throws {
        let suite = "sg.aworthy.tests." + UUID().uuidString
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = item("Notes.pdf")
        try Data("notes".utf8).write(to: a.url)
        let tools = InboxToolkit(defaults: settings)
        tools.shelf.add([a])
        tools.updatePins([a, InboxFile(url: root, date: Date(), source: .all)], remove: false)
        let renamed = try InboxChange.rename(a.url, stem: "Handout")
        tools.applied(renamed, undo: false)
        let restored = InboxToolkit(defaults: settings)
        #expect(restored.shelf.files.isEmpty)
        #expect(restored.folders == [root])
        #expect(restored.favourites.files.first?.name == "Handout.pdf")
        let second = try InboxChange.rename(renamed.destination, stem: "Test")
        tools.applied(second, undo: false)
        for change in [second, renamed] {
            try change.undo()
            tools.applied(change, undo: true)
        }
        #expect(InboxToolkit(defaults: settings).favourites.files.first?.name == a.name)
        #expect(tools.shelf.files.first?.name == a.name)
        tools.updatePins([a], remove: true)
        #expect(InboxToolkit(defaults: settings).favourites.files.map(\.url) == [root])
    }

    @Test func duplicatesCompareContentsWithReadLimitsAndNoDeletions() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = item("A.pdf"), b = item("B.pdf", .telegram), c = item("C.pdf")
        let linked = item("linked.pdf")
        let hard = item("hard.pdf")
        var cloud = item("cloud.pdf")
        cloud.cloudOnly = true
        let outside = item("outside.pdf", .documents)
        for file in [a, b, c, cloud, outside] {
            try Data((file.name == "C.pdf" ? "bbbb" : "aaaa").utf8).write(to: file.url)
        }
        try FileManager.default.createSymbolicLink(at: linked.url, withDestinationURL: a.url)
        try FileManager.default.linkItem(at: a.url, to: hard.url)
        let files = [a, b, c, cloud, linked, hard, outside]
        let result = InboxDuplicates.find(in: files)
        #expect(result.groups == [[a, b]])
        #expect(result.examined == 3)
        #expect(result.skipped == 4)
        #expect(InboxDuplicates.find(in: files, budget: 7).groups.isEmpty)
        #expect(InboxListing(duplicates: result.groups, search: "B.pdf").fileCount == 2)
        #expect(InboxListing(duplicates: result.groups, search: "C.pdf").fileCount == 0)
        #expect(try Data(contentsOf: b.url) == Data("aaaa".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 7)
    }

    @Test func queriesUseSingaporeDateAndKnownOutputsOnly() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-09-10T16:01:00Z"))
        let later = now.addingTimeInterval(-120)
        let a = item("Econ.pdf", .claudeOutputs, date: now)
        let b = item("ChatGPT report.pdf", date: now)
        let c = item("Chemistry.pdf", date: now)
        let d = item("Earlier.pdf", .claudeOutputs, date: later)
        var manual = item("Selected.pdf", date: now)
        manual.relativeFolder = "ChatGPT"
        let files = [a, b, c, d, manual]
        let today = InboxCommand.outputs(daysAgo: 0, claudeOnly: false, search: "")
        let yesterday = InboxCommand.outputs(daysAgo: 1, claudeOnly: true, search: "")
        #expect(today.recent(files, search: "", now: now) == [a, b, manual])
        #expect(yesterday.recent(files, search: "", now: now) == [d])
        #expect(InboxCommand.recent(daysAgo: 0, search: "Chem").recent(files, search: "Chem", now: now) == [c])
    }

    @Test func dividerClampsPanelsWhileAllowingAWiderPreview() {
        for width: CGFloat in [810, 960, 1200, 1600] {
            #expect(InboxLayout.listWidth(in: width, fraction: 0.01) >= 260)
            #expect(InboxLayout.listWidth(in: width, fraction: 1.2) <= width - 405)
            #expect(InboxLayout.listWidth(in: width, fraction: 0.3) < InboxLayout.listWidth(in: width))
        }
    }
}
