import AppKit
import DesktopCore
import Testing
@testable import DesktopFeatures

private let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
private let frame = CGRect(x: 898, y: 118, width: 1144, height: 1534)
private let bar = CGRect(x: 0, y: 922 - TopBarLayout.height, width: 1470, height: TopBarLayout.height)
private let guide = LauncherPhotoGuide(wallpaper: URL(fileURLWithPath: "/example.png"), bytes: 5,
                                       modified: .distantPast, pixels: CGSize(width: 2940, height: 1912), photo: frame)

@Test func photoKeepsItsCentreAndReservesClearanceBelowTheBar() throws {
    let viewport = try #require(guide.viewport(display: screen, launcher: bar, scale: 2))
    #expect(viewport.midX == screen.midX)
    #expect(viewport.maxY == screen.maxY - frame.minY / 2)
    #expect(viewport.width == frame.width / 2)
    #expect(viewport.minY + frame.height / 2 == bar.minY - 12)
    #expect(viewport.minY >= screen.minY)
    let offset = screen.offsetBy(dx: -1470, dy: -270)
    #expect(guide.viewport(display: offset, launcher: bar.offsetBy(dx: -1470, dy: -270), scale: 2)
            == viewport.offsetBy(dx: -1470, dy: -270))
}

@Test func photoLayoutSkipsMismatchesAndDoesNotCropOrMoveAnUnobstructedPhoto() {
    #expect(guide.viewport(display: screen, launcher: bar, scale: 1) == nil)
    #expect(guide.viewport(display: screen, launcher: bar.offsetBy(dx: -1470, dy: 0), scale: 2) == nil)
    #expect(guide.viewport(display: screen, launcher: bar.offsetBy(dx: 0, dy: -200), scale: 2) == nil)
    #expect(guide.viewport(display: screen, launcher: CGRect(x: 0, y: 920, width: 1470, height: 36), scale: 2) == nil)
}

@Test func photoLayoutLeavesOtherWallpapersAlone() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "wallpaper.png")
    try Data("image".utf8).write(to: url)
    let modified = try #require(url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    let original = LauncherPhotoGuide(wallpaper: url, bytes: 5, modified: modified, pixels: screen.size, photo: frame)
    #expect(original.matches(url))
    #expect(!original.matches(dir.appending(path: "other.png")))
    try Data("replacement".utf8).write(to: url)
    #expect(!original.matches(URL(fileURLWithPath: url.path)))
}
