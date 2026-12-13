import AppKit
import DesktopCore
import Testing
@testable import DesktopFeatures

@MainActor @Test func stickerFilesCoverTheWorkspaceAndQuickAppsWithoutUsingArbitraryPinPaths() {
    let titles = DockWorkspace.allCases.flatMap(\.tools).flatMap(\.menuMembers).map(\.rawValue)
        + QuickApps.catalogue.map(\.name) + ["Shitbox", "More", "Bin", "Settings", "Downloads"]
    let files = Set(titles.compactMap { DockStickers.filename(for: $0) })
    #expect(files.count == Set(titles).count)
    #expect(DockStickers.filename(for: "Claude Duet") == "claude-duet.png")
    #expect(DockStickers.filename(for: "Lure Master") == "lure-master.png")
    #expect(DockStickers.filename(for: "GitHub") == "github.png")
    #expect(DockStickers.filename(for: "Shitbox") == "shitbox.png")
    #expect(DockStickers.filename(for: "../github") == nil)
    #expect(DockStickers.filename(for: "Unrelated App") == nil)
}

@MainActor @Test func optionalStickersAreBoundedCachedAndFailIndependently() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    func write(_ file: String, height: Int) throws {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: height,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: root.appending(path: file))
    }
    try write("github.png", height: 512)
    try write("more.png", height: 256)
    try Data("invalid".utf8).write(to: root.appending(path: "class.png"))
    let art = DockStickers(directory: root)
    #expect(art["More"] == nil)
    #expect(art["Shitbox"] == nil)
    #expect(art["Class"] == nil)
    #expect(DockStickers(directory: nil)["GitHub"] == nil)
    let sticker = try #require(art["GitHub"])
    #expect(sticker.size == NSSize(width: 256, height: 256))
    #expect(sticker === art["GitHub"])
}
