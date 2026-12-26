import AppKit
import CoreGraphics
import CryptoKit
import DesktopCore
import Foundation

/// Changes a static image on one display after the user has checked the current Space.
@MainActor
public final class WallpaperAdapter: NSObject, SurfaceAdapter {
    public static let kind = "wallpaper"
    private let mediaDirectory: URL
    private let workspace = NSWorkspace.shared
    private var confirmedDisplay: String?

    public init(mediaDirectory: URL) {
        self.mediaDirectory = mediaDirectory
        super.init()
        workspace.notificationCenter.addObserver(
            self, selector: #selector(invalidateConfirmation),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        workspace.notificationCenter.addObserver(
            self, selector: #selector(invalidateConfirmation),
            name: NSWorkspace.willSleepNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(invalidateConfirmation),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    /// Call after checking Mission Control and verifying in Wallpaper settings that
    /// the selected desktop uses one static picture.
    public func confirmSingleDesktopSpace() throws {
        confirmedDisplay = try onlyDisplay().identifier
    }

    public func makeChange(imageAt url: URL) throws -> DesktopChange {
        let display = try qualifiedDisplay()
        let target = DesktopTarget(kind: Self.kind, identifier: display.identifier)
        let current = try snapshot(on: display.screen)
        let image = try StaticImage(url: url, allowsStaticHEIC: true)
        let desired = WallpaperSnapshot(sourcePath: nil, image: image.data, options: current.options)
        return DesktopChange(target: target, desired: try encode(desired), precondition: .unchanged(try encode(current)))
    }

    public func capture(_ target: DesktopTarget) throws -> Data? {
        let display = try qualifiedDisplay(target)
        return try encode(snapshot(on: display.screen))
    }

    public func validate(_ state: Data?, for target: DesktopTarget) throws {
        _ = try qualifiedDisplay(target)
        let snapshot = try decode(state)
        let image = try StaticImage(data: snapshot.image, allowsStaticHEIC: true)
        guard CGImageSourceCreateImageAtIndex(image.source, 0, nil) != nil else {
            throw IntegrationFailure.invalidImage
        }
        _ = try snapshot.options.values()
    }

    public func write(_ state: Data?, to target: DesktopTarget) throws {
        let display = try qualifiedDisplay(target)
        let snapshot = try decode(state)
        let image = try StaticImage(data: snapshot.image, allowsStaticHEIC: true)
        let retained = retainedURL(for: image)

        let source: URL
        if let path = snapshot.sourcePath,
           let original = try? StaticImage(url: URL(fileURLWithPath: path), allowsStaticHEIC: true),
           original.data == image.data {
            source = URL(fileURLWithPath: path)
        } else {
            try FileManager.default.createDirectory(
                at: mediaDirectory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            if (try? StaticImage(url: retained, allowsStaticHEIC: true).data) != image.data {
                try image.data.write(to: retained, options: .atomic)
            }
            source = retained
        }
        // Recheck the active display immediately before asking AppKit to apply.
        _ = try qualifiedDisplay(target)
        try workspace.setDesktopImageURL(source, for: display.screen, options: snapshot.options.values())
    }

    public func matches(_ actual: Data?, expected: Data?, for target: DesktopTarget) -> Bool {
        guard let actual = try? decode(actual), let expected = try? decode(expected),
              actual.image == expected.image, actual.options.equivalent(to: expected.options),
              let expectedImage = try? StaticImage(data: expected.image, allowsStaticHEIC: true) else { return false }
        let retainedPath = retainedURL(for: expectedImage).standardizedFileURL.path
        return actual.sourcePath == (expected.sourcePath ?? retainedPath) || actual.sourcePath == retainedPath
    }

    private func snapshot(on screen: NSScreen) throws -> WallpaperSnapshot {
        guard let url = workspace.desktopImageURL(for: screen),
              let options = workspace.desktopImageOptions(for: screen),
              let image = try? StaticImage(url: url, allowsStaticHEIC: true) else {
            throw IntegrationFailure.blocked("Choose a static PNG, JPEG or single-image HEIC in Wallpaper settings before using the wallpaper adapter.")
        }
        return WallpaperSnapshot(
            sourcePath: url.standardizedFileURL.path,
            image: image.data,
            options: try WallpaperOptions(options)
        )
    }

    @objc private func invalidateConfirmation(_ notification: Notification) {
        confirmedDisplay = nil
    }

    private func qualifiedDisplay(_ target: DesktopTarget? = nil) throws -> (screen: NSScreen, identifier: String) {
        let display = try onlyDisplay()
        guard display.identifier == confirmedDisplay else {
            throw IntegrationFailure.blocked("Confirm that you are on the same single desktop Space and that it uses a static picture.")
        }
        if let target {
            guard target.kind == Self.kind, target.identifier == display.identifier else {
                throw IntegrationFailure.blocked("Reconnect the display used for the original wallpaper.")
            }
        }
        return display
    }

    private func onlyDisplay() throws -> (screen: NSScreen, identifier: String) {
        var physicalDisplayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &physicalDisplayCount) == .success,
              physicalDisplayCount == 1, NSScreen.screens.count == 1,
              let screen = NSScreen.screens.first,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
              let identifier = CFUUIDCreateString(nil, uuid) as String? else {
            throw IntegrationFailure.blocked("Wallpaper changes require one identifiable connected display.")
        }
        return (screen, identifier)
    }

    private func retainedURL(for image: StaticImage) -> URL {
        let name = SHA256.hash(data: image.data).map { String(format: "%02x", $0) }.joined()
        return mediaDirectory.appendingPathComponent(name).appendingPathExtension(image.fileExtension)
    }

    private func decode(_ state: Data?) throws -> WallpaperSnapshot {
        guard let state, let decoded = try? JSONDecoder().decode(WallpaperSnapshot.self, from: state) else {
            throw IntegrationFailure.invalidSnapshot
        }
        return decoded
    }

    private func encode(_ state: WallpaperSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(state)
    }
}

private struct WallpaperSnapshot: Codable {
    let sourcePath: String?
    let image: Data
    let options: WallpaperOptions
}

/// Shared with `DesktopWallpaperSwitcher`, which keeps the options of each desktop's earlier picture.
struct WallpaperOptions: Codable {
    let scaling: UInt?
    let clipping: Bool?
    let rgba: [Double]?

    init(_ options: [NSWorkspace.DesktopImageOptionKey: Any]) throws {
        guard options.keys.allSatisfy({ [.imageScaling, .allowClipping, .fillColor].contains($0) }) else {
            throw IntegrationFailure.blocked("The current wallpaper uses options this app cannot restore.")
        }
        if let stored = options[.imageScaling] {
            guard let value = (stored as? NSNumber)?.uintValue, NSImageScaling(rawValue: value) != nil else {
                throw IntegrationFailure.invalidSnapshot
            }
            scaling = value
        } else {
            scaling = nil
        }
        if let stored = options[.allowClipping] {
            guard let value = stored as? NSNumber else { throw IntegrationFailure.invalidSnapshot }
            clipping = value.boolValue
        } else {
            clipping = nil
        }
        if let stored = options[.fillColor] {
            guard let color = (stored as? NSColor)?.usingColorSpace(.extendedSRGB) else {
                throw IntegrationFailure.invalidSnapshot
            }
            rgba = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        } else {
            rgba = nil
        }
    }

    func values() throws -> [NSWorkspace.DesktopImageOptionKey: Any] {
        var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
        if let scaling {
            guard NSImageScaling(rawValue: scaling) != nil else { throw IntegrationFailure.invalidSnapshot }
            options[.imageScaling] = NSNumber(value: scaling)
        }
        if let clipping { options[.allowClipping] = NSNumber(value: clipping) }
        if let rgba {
            guard rgba.count == 4, rgba.allSatisfy(\.isFinite) else { throw IntegrationFailure.invalidSnapshot }
            let components = rgba.map(CGFloat.init(_:))
            options[.fillColor] = NSColor(colorSpace: .extendedSRGB, components: components, count: components.count)
        }
        return options
    }

    func equivalent(to other: Self) -> Bool {
        guard scaling == other.scaling, clipping == other.clipping else { return false }
        switch (rgba, other.rgba) {
        case (nil, nil):
            return true
        case let (left?, right?):
            return left.count == right.count && zip(left, right).allSatisfy { abs($0 - $1) < 0.000_001 }
        default:
            return false
        }
    }
}
