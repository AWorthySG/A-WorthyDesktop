import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DesktopFeatures

@MainActor
@Test func launcherAndCompanionRestoreThePersistedOriginal() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let sprite = try makeSprite(at: directory)
    let app = try makeApplication(in: directory, id: "com.example.sample", name: "Sample")
    let controller = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)

    try controller.addApplications([app, app])
    let entry = try #require(controller.applications.first)
    #expect(controller.applications.count == 1)
    let launchURL = try #require(entry.applicationURL())
    let originalIdentity = try #require(LauncherEntry.fileIdentity(app))
    #expect(LauncherEntry.fileIdentity(launchURL) == originalIdentity)
    controller.setThemeIcon(sprite)
    controller.useThemeIcon(for: entry)
    controller.toggleFavorite(entry)
    controller.setMenuBarVisible(true)
    controller.setTopBarVisible(true)
    controller.setMascotVisible(true)
    controller.setMascotCorner(.topLeft)
    controller.launch(entry)
    #expect(controller.lastError != nil)

    let reopened = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)
    #expect(reopened.menuBarVisible)
    #expect(reopened.topBarVisible)
    #expect(reopened.mascotVisible)
    #expect(reopened.mascotCorner == .topLeft)
    #expect(reopened.applications.first?.favorite == true)
    #expect(reopened.applications.first?.icon != nil)

    try reopened.restoreOriginals()
    let restored = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)
    #expect(!restored.menuBarVisible)
    #expect(!restored.topBarVisible)
    #expect(!restored.mascotVisible)
    #expect(restored.mascotCorner == .bottomRight)
    #expect(restored.applications.isEmpty)
}

@MainActor
@Test func companionStickerSurvivesReopeningAndRestoresTheDefault() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let art = try makeSprite(at: directory)
    let stickerURLs = ["sticker-reading": art, "sticker-cheer": art]
    let oldPreferences: [String: Any] = [
        "menuBarVisible": false,
        "mascotVisible": false,
        "mascotCorner": "bottomRight",
        "applications": [],
    ]
    try JSONSerialization.data(withJSONObject: [
        "version": 1, "original": oldPreferences, "current": oldPreferences,
    ]).write(to: file)
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true, stickerURLs: stickerURLs)

    #expect(controller.lastError == nil)
    #expect(!controller.topBarVisible)
    #expect(controller.availableMascotStickers == [.reading, .cheer])
    #expect(controller.mascotSticker == .reading)
    #expect(controller.mascotPreviewImage != nil)
    controller.setMascotSticker(.cheer)
    #expect(controller.mascotSticker == .cheer)
    controller.setStickerURLs(["sticker-reading": art])
    #expect(controller.mascotSticker == .reading)
    controller.setStickerURLs(stickerURLs)
    #expect(controller.mascotSticker == .cheer)

    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true, stickerURLs: stickerURLs)
    #expect(reopened.mascotSticker == .cheer)
    try reopened.restoreOriginals()
    #expect(reopened.mascotSticker == .reading)
    #expect(!reopened.hasChangesToRestore)
}

@MainActor
@Test func invalidApplicationBatchPreservesEarlierLauncherState() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let original = try makeApplication(in: directory, id: "com.example.first", name: "First")
    let candidate = try makeApplication(in: directory, id: "com.example.second", name: "Second")
    let invalid = directory.appending(path: "missing.app")
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)

    try controller.addApplications([original])
    #expect(throws: (any Error).self) { try controller.addApplications([candidate, invalid]) }
    #expect(controller.applications.map(\.name) == ["First"])
    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(reopened.applications.map(\.name) == ["First"])
}

@MainActor
@Test func unreadableSettingsRemainAvailableForRecovery() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let invalid = Data("unreadable settings".utf8)
    try invalid.write(to: file)

    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(controller.lastError != nil)
    controller.setMenuBarVisible(true)
    #expect(!controller.menuBarVisible)
    #expect(throws: (any Error).self) { try controller.restoreOriginals() }
    #expect(try Data(contentsOf: file) == invalid)
}

private func makeTestDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "AWorthyDesktopFeatures-\(UUID().uuidString)", directoryHint: .isDirectory)
        .standardizedFileURL
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func makeApplication(in directory: URL, id: String, name: String) throws -> URL {
    let app = directory.appending(path: "\(name).app", directoryHint: .isDirectory)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist: [String: String] = [
        "CFBundleIdentifier": id,
        "CFBundlePackageType": "APPL",
        "CFBundleDisplayName": name,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appending(path: "Info.plist"))
    return app
}

private func makeSprite(at directory: URL) throws -> URL {
    let file = directory.appending(path: "sprite.png")
    let context = try #require(CGContext(
        data: nil, width: 1536, height: 2288, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    let pixels = try #require(context.makeImage())
    let image = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(image, pixels, nil)
    try #require(CGImageDestinationFinalize(image))
    return file
}
