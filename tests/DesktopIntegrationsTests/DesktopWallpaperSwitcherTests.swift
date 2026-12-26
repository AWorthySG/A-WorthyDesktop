import AppKit
import CoreGraphics
import DesktopCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DesktopIntegrations

/// Three pretend desktops, each with its own picture. Nothing here touches the real wallpaper.
@MainActor
private final class FakeDesk: WallpaperDesk {
    var active = 1
    var pictures: [Int: URL]
    var writes = 0
    var failNextWrite = false

    init(_ pictures: [Int: URL]) { self.pictures = pictures }

    func showing() throws -> (url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]) {
        guard let url = pictures[active] else { throw IntegrationFailure.blocked("No picture.") }
        return (url, [.allowClipping: NSNumber(value: true)])
    }

    func show(_ url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]) throws {
        if failNextWrite {
            failNextWrite = false
            throw IntegrationFailure.blocked("Wallpaper change failed.")
        }
        pictures[active] = url
        writes += 1
    }

    func open(_ desktop: Int, with switcher: DesktopWallpaperSwitcher) {
        active = desktop
        switcher.visit(desktop)
    }
}

private func makeFixture() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true).resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root.resolvingSymlinksInPath()
}

private func makePicture(_ name: String, gray: CGFloat, in root: URL) throws -> URL {
    let context = try #require(CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(CGColor(gray: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let image = try #require(context.makeImage())
    let url = root.appendingPathComponent(name).appendingPathExtension("png")
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return url
}

@MainActor @Test func eachDesktopShowsItsPictureAndGetsTheEarlierOneBack() throws {
    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let one = try makePicture("one", gray: 0.1, in: root)
    let two = try makePicture("two", gray: 0.3, in: root)
    let teach = try makePicture("teach", gray: 0.6, in: root)
    let dev = try makePicture("dev", gray: 0.9, in: root)
    let storage = root.appendingPathComponent("desktop-wallpapers.json")
    let media = root.appendingPathComponent("Wallpapers", isDirectory: true)
    let desk = FakeDesk([1: one, 2: two, 3: two])

    let switcher = DesktopWallpaperSwitcher(storageURL: storage, mediaDirectory: media, desk: desk)
    try switcher.choose(imageAt: teach, for: 1)
    try switcher.choose(imageAt: dev, for: 2)
    desk.open(1, with: switcher)
    #expect(desk.writes == 0)

    try switcher.setEnabled(true)
    for desktop in [1, 2, 3, 1, 2] { desk.open(desktop, with: switcher) }
    #expect(desk.writes == 2)
    #expect(switcher.note == nil)
    let first = try #require(desk.pictures[1])
    let second = try #require(desk.pictures[2])
    #expect(try Data(contentsOf: first) == Data(contentsOf: teach))
    #expect(try Data(contentsOf: second) == Data(contentsOf: dev))
    #expect(desk.pictures[3] == two)

    // After a restart the saved file still says what to put back.
    let restarted = DesktopWallpaperSwitcher(storageURL: storage, mediaDirectory: media, desk: desk)
    try restarted.setEnabled(false)
    #expect(restarted.settings.awaitingReturn == [1, 2])
    desk.open(2, with: restarted)
    #expect(desk.pictures[2]?.path == two.path)
    desk.open(1, with: restarted)
    #expect(desk.pictures[1]?.path == one.path)
    #expect(desk.writes == 4)
    #expect(!restarted.settings.hasChanges)
    #expect(restarted.note == nil)
}

@MainActor @Test(arguments: [false, true])
func failedReplacementKeepsTheOriginalUnlessTheUserChangedPictures(manualChange: Bool) throws {
    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let original = try makePicture("original", gray: 0.1, in: root)
    let first = try makePicture("first", gray: 0.4, in: root)
    let replacement = try makePicture("replacement", gray: 0.7, in: root)
    let storage = root.appendingPathComponent("desktop-wallpapers.json")
    let media = root.appendingPathComponent("Wallpapers", isDirectory: true)
    let desk = FakeDesk([1: original])
    let switcher = DesktopWallpaperSwitcher(storageURL: storage, mediaDirectory: media, desk: desk)
    try switcher.choose(imageAt: first, for: 1)
    try switcher.setEnabled(true)
    desk.open(1, with: switcher)
    try switcher.choose(imageAt: replacement, for: 1)
    let beforeFailure = switcher.settings
    desk.failNextWrite = true
    desk.open(1, with: switcher)
    #expect(switcher.note != nil)
    #expect(desk.writes == 1)

    let restarted = DesktopWallpaperSwitcher(storageURL: storage, mediaDirectory: media, desk: desk)
    #expect(restarted.settings == beforeFailure)
    let expected = manualChange ? try makePicture("manual", gray: 0.9, in: root) : original
    if manualChange { desk.pictures[1] = expected }
    try restarted.setEnabled(false)
    desk.open(1, with: restarted)
    #expect(desk.pictures[1]?.path == expected.path)
    #expect(!restarted.settings.hasChanges)
}

@MainActor @Test func aDesktopWhosePictureCannotBePutBackIsLeftAlone() throws {
    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let moving = root.appendingPathComponent("moving.heic")
    try Data("not a still picture".utf8).write(to: moving)
    let teach = try makePicture("teach", gray: 0.6, in: root)
    let desk = FakeDesk([1: moving])
    let switcher = DesktopWallpaperSwitcher(
        storageURL: root.appendingPathComponent("desktop-wallpapers.json"),
        mediaDirectory: root.appendingPathComponent("Wallpapers", isDirectory: true), desk: desk
    )
    try switcher.choose(imageAt: teach, for: 1)
    try switcher.setEnabled(true)
    desk.open(1, with: switcher)
    #expect(desk.writes == 0)
    #expect(desk.pictures[1] == moving)
    #expect(!switcher.settings.hasChanges)
    #expect(switcher.note?.contains("Desktop 1") == true)
    #expect(throws: IntegrationFailure.self) { try switcher.choose(imageAt: moving, for: 2) }
}

@MainActor @Test func theKeptCopyReturnsWhenTheEarlierFileHasGone() throws {
    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let one = try makePicture("one", gray: 0.1, in: root)
    let earlier = try Data(contentsOf: one)
    let teach = try makePicture("teach", gray: 0.6, in: root)
    let desk = FakeDesk([1: one])
    let switcher = DesktopWallpaperSwitcher(
        storageURL: root.appendingPathComponent("desktop-wallpapers.json"),
        mediaDirectory: root.appendingPathComponent("Wallpapers", isDirectory: true), desk: desk
    )
    try switcher.choose(imageAt: teach, for: 1)
    try switcher.setEnabled(true)
    desk.open(1, with: switcher)
    try FileManager.default.removeItem(at: one)

    try switcher.setEnabled(false)
    desk.open(1, with: switcher)
    let returned = try #require(desk.pictures[1])
    #expect(returned.path != one.path)
    #expect(try Data(contentsOf: returned) == earlier)
    #expect(!switcher.settings.hasChanges)
}
