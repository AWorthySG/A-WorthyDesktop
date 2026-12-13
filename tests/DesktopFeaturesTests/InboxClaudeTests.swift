import Foundation
import Testing
@testable import DesktopFeatures

@Test func claudeOutputsSearchesNestedFoldersAndKeepsDistinctOriginals() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let first = root.appending(path: "Economics/13 December 2026, Sunday/Answers.pdf")
    let second = root.appending(path: "Biology/Answers.pdf")
    let image = root.appending(path: "Diagram.png")
    let modified = Date(timeIntervalSince1970: 1_700_000_000)
    for file in [image, first, second] {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        let date = file == image ? modified.addingTimeInterval(60) : modified
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    let scan = InboxFile.scanClaudeOutputs(at: root)
    #expect(scan.unavailable.isEmpty)
    // Directory enumeration may canonicalise the temporary directory to /private/var.
    let actual = scan.files.map { $0.url.standardizedFileURL.path }
    let expected = [image, second, first].map { $0.standardizedFileURL.path }
    #expect(actual == expected)
    #expect(scan.files.allSatisfy { $0.source == .claudeOutputs })
    #expect(InboxFile.Filter.claudeOutputs.rawValue == "Claude Outputs")
    let search = scan.files.filter { $0.matches(.claudeOutputs, search: "ANSWERS dec econ") }
    #expect(search.map { $0.url.standardizedFileURL.path } == [first.standardizedFileURL.path])
    let photos = scan.files.filter { $0.matches(.photos, search: "") }
    #expect(photos.map { $0.url.standardizedFileURL.path } == [image.standardizedFileURL.path])
    #expect(scan.files.filter { $0.matches(.pdf, search: "answer") }.count == 2)
    let hit = InboxFile(url: first, date: .now, source: .documents)
    #expect(!hit.matches(.claudeOutputs, search: ""))
    #expect(InboxFile.merge(local: scan.files, indexed: [hit]) == scan.files)
}

@Test func claudeOutputsSkipsHiddenPartialPackageAndLinkedItems() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let root = base.appending(path: "Outputs", directoryHint: .isDirectory)
    let other = base.appending(path: "Elsewhere/Other.pdf")
    try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: other)
    for name in [".hidden.pdf", ".private/Notes.pdf", "Answers.pdf.part",
                 "Gallery.photoslibrary/Photo.png", "Tool.app/Contents/Notes.txt"] {
        let file = root.appending(path: name)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
    }
    try fm.createSymbolicLink(at: root.appendingPathComponent("Link.pdf"), withDestinationURL: other)
    try fm.createSymbolicLink(at: root.appendingPathComponent("Folder"), withDestinationURL: other.deletingLastPathComponent())
    let scan = InboxFile.scanClaudeOutputs(at: root)
    #expect(scan.unavailable.isEmpty)
    #expect(scan.files.isEmpty)
    let link = base.appendingPathComponent("LinkedRoot")
    try fm.createSymbolicLink(at: link, withDestinationURL: other.deletingLastPathComponent())
    let linked = InboxFile.scanClaudeOutputs(at: link)
    #expect(linked.files.isEmpty)
    #expect(!linked.unavailable.isEmpty)
}

@Test func missingClaudeOutputsIsUnavailableAndNeverCreated() {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let scan = InboxFile.scanClaudeOutputs(at: root)
    #expect(scan.files.isEmpty)
    #expect(!scan.unavailable.isEmpty)
    #expect(!fm.fileExists(atPath: root.path))
}
