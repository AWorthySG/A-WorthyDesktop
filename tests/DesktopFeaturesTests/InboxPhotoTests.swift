import Foundation
import Testing
@testable import DesktopFeatures

@Test func photosFilterRecognizesImageTypesAndSearchesByFileName() {
    let folder = FileManager.default.temporaryDirectory
    for ext in ["HEIC", "heif", "JpG", "JPEG", "png", "webp", "RAW", "DNG", "CR3", "bmp"] {
        let item = InboxFile(url: folder.appendingPathComponent("Garden Visit." + ext), date: .now, source: .downloads)
        #expect(item.isPhoto)
        #expect(item.matches(.photos, search: "VISIT gar"))
        #expect(!item.matches(.photos, search: "holiday"))
        #expect(item.matches(.downloads, search: ""))
        #expect(!item.matches(.documents, search: ""))
    }
    for name in ["Notes.pdf", "Screen Recording.mov", "Photo.jpg.part", "notes.txt", "README"] {
        let item = InboxFile(url: folder.appendingPathComponent(name), date: .now, source: .downloads)
        #expect(!item.matches(.photos, search: ""))
    }
}

@Test func photosScanKeepsOriginalSourcesAndSkipsNestedOrIncompleteFiles() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let downloads = root.appending(path: "Downloads", directoryHint: .isDirectory)
    let desktop = root.appending(path: "Desktop", directoryHint: .isDirectory)
    let pictures = root.appending(path: "Pictures", directoryHint: .isDirectory)
    let telegram = downloads.appending(path: "Telegram Desktop", directoryHint: .isDirectory)
    let library = pictures.appending(path: "Photos Library.photoslibrary", directoryHint: .isDirectory)
    let album = pictures.appending(path: "Album", directoryHint: .isDirectory)
    for dir in [desktop, telegram, library, album] {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    let saved = downloads.appendingPathComponent("Saved.png")
    for file in [saved, telegram.appendingPathComponent("Shared.JPG"), desktop.appendingPathComponent("Camera.HEIC"),
                 desktop.appendingPathComponent("Screenshot today.png"), pictures.appendingPathComponent("Family.webp"),
                 pictures.appendingPathComponent(".hidden.jpg"), pictures.appendingPathComponent("Other.pdf"),
                 pictures.appendingPathComponent("Partial.jpeg.crdownload"), library.appendingPathComponent("Private.png"),
                 album.appendingPathComponent("Nested.png")] {
        try Data().write(to: file)
    }
    try fm.createSymbolicLink(at: pictures.appendingPathComponent("Link.png"), withDestinationURL: saved)

    let scan = InboxFile.scan(downloads: downloads, screenshots: desktop, desktop: desktop, pictures: pictures)
    #expect(scan.unavailable.isEmpty)
    #expect(scan.files.count == 5)
    let images = scan.files.filter { $0.matches(.photos, search: "") }
    #expect(Set(images.map(\.name)) == ["Saved.png", "Shared.JPG", "Camera.HEIC", "Screenshot today.png", "Family.webp"])
    #expect(images.filter { $0.source == .downloads }.map(\.name) == ["Saved.png"])
    #expect(images.filter { $0.source == .telegram }.map(\.name) == ["Shared.JPG"])
    #expect(images.filter { $0.source == .screenshots }.map(\.name) == ["Screenshot today.png"])

    let overlap = InboxFile.scan(downloads: downloads, screenshots: desktop, desktop: desktop, pictures: downloads)
    #expect(overlap.files.filter { $0.name == "Saved.png" }.map(\.source) == [.downloads])
    let bounded = InboxFile.scan(downloads: downloads, screenshots: desktop, desktop: desktop, pictures: pictures, limit: 1)
    #expect(bounded.files.filter { $0.source == .photos }.count == 1)
}
