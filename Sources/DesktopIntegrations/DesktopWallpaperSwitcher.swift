import AppKit
import CoreGraphics
import CryptoKit
import DesktopCore
import Foundation

/// The picture on the active desktop. Tests replace it, so they never touch the real wallpaper.
@MainActor
protocol WallpaperDesk {
    func showing() throws -> (url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any])
    func show(_ url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]) throws
}

@MainActor
private struct SystemDesk: WallpaperDesk {
    func showing() throws -> (url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]) {
        let screen = try onlyScreen()
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            throw IntegrationFailure.blocked("macOS did not report the picture on this desktop.")
        }
        return (url, NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
    }

    func show(_ url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]) throws {
        try NSWorkspace.shared.setDesktopImageURL(url, for: onlyScreen(), options: options)
    }

    private func onlyScreen() throws -> NSScreen {
        var displays: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &displays) == .success, displays == 1,
              NSScreen.screens.count == 1, let screen = NSScreen.screens.first else {
            throw IntegrationFailure.blocked("Desktop pictures change only while one display is connected.")
        }
        return screen
    }
}

/// Gives desktops 1 to 3 their own still picture. macOS lets an app set the picture of the active
/// desktop only, so each desktop changes when the user opens it. The earlier picture of each
/// desktop is kept and put back the same way after the feature is turned off.
@MainActor
public final class DesktopWallpaperSwitcher {
    public private(set) var settings = DesktopWallpapers()
    /// Why the last visit left a desktop alone, in words for the user.
    public private(set) var note: String?
    /// Called after the settings or the note change.
    public var onChange: (@MainActor () -> Void)?

    private let storageURL: URL
    private let mediaDirectory: URL
    private let desk: any WallpaperDesk
    private var storageBlocked = false

    public convenience init(storageURL: URL, mediaDirectory: URL) {
        self.init(storageURL: storageURL, mediaDirectory: mediaDirectory, desk: SystemDesk())
    }

    init(storageURL: URL, mediaDirectory: URL, desk: any WallpaperDesk) {
        self.storageURL = storageURL
        self.mediaDirectory = mediaDirectory
        self.desk = desk
        do {
            settings = try JSONDecoder().decode(DesktopWallpapers.self, from: Data(contentsOf: storageURL))
        } catch CocoaError.fileReadNoSuchFile {
            // Nothing saved yet.
        } catch {
            storageBlocked = true
            note = Self.unreadable
        }
    }

    /// Keeps a private copy of a still PNG, JPEG or single-image HEIC and uses it for the desktop.
    public func choose(imageAt url: URL, for desktop: Int) throws {
        guard DesktopWallpapers.numbers.contains(desktop) else {
            throw IntegrationFailure.blocked("Choose a picture for desktop 1, 2 or 3.")
        }
        let image = try StaticImage(url: url, allowsStaticHEIC: true)
        var next = settings
        next.setPicture(Self.path(try retain(image)), for: desktop)
        try save(next)
    }

    public func removePicture(for desktop: Int) throws {
        var next = settings
        next.setPicture(nil, for: desktop)
        try save(next)
    }

    public func setEnabled(_ enabled: Bool) throws {
        var next = settings
        next.enabled = enabled
        try save(next)
    }

    /// Call each time an ordinary desktop becomes active, with its Mission Control number.
    /// Changes the picture of that desktop at most, and only when its current picture can be put back.
    public func visit(_ desktop: Int?) {
        guard !storageBlocked, let desktop, DesktopWallpapers.numbers.contains(desktop),
              settings.enabled || settings.hasChanges else { return }
        defer { onChange?() }
        do {
            let current = try desk.showing()
            let showing = known(current.url, desktop: desktop)
            var next = settings
            switch settings.step(desktop: desktop, showing: showing) {
            case .leave:
                next.record(.leave, desktop: desktop, showing: showing)
                try save(next)
            case let .show(picture):
                let target = URL(fileURLWithPath: picture)
                _ = try StaticImage(url: target, allowsStaticHEIC: true)
                var backup: DesktopWallpapers.Original?
                if settings.needsBackup(desktop: desktop, showing: showing) {
                    backup = try original(at: current.url, options: current.options, desktop: desktop)
                }
                next.record(.show(picture), desktop: desktop, showing: showing, backup: backup)
                let previous = settings
                try save(next)
                do {
                    try desk.show(target, options: current.options)
                } catch {
                    // Save before switching for crash recovery. If the replacement didn't take,
                    // keep the last successful picture and its original backup for undo or retry.
                    if let visible = try? desk.showing(), known(visible.url, desktop: desktop) != picture {
                        try save(previous)
                    }
                    throw error
                }
            case let .putBack(original):
                let earlier = try restorable(original, desktop: desktop)
                try desk.show(earlier.url, options: earlier.options)
                next.record(.putBack(original), desktop: desktop, showing: showing)
                try save(next)
            }
            note = nil
        } catch {
            note = error.localizedDescription
        }
    }

    private static let unreadable = "The saved desktop pictures could not be read. Keep the existing file for recovery."

    private static func path(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// macOS can report a file under another path than the one it was given. A picture with the
    /// same bytes as the one chosen for this desktop, or last put on it, counts as that picture.
    private func known(_ url: URL, desktop: Int) -> String {
        let path = Self.path(url)
        let entry = settings.desktops[desktop - 1]
        let candidates = [entry.picture, entry.applied].compactMap { $0 }
        guard !candidates.contains(path),
              let data = try? StaticImage(url: url, allowsStaticHEIC: true).data else { return path }
        return candidates.first { candidate in
            (try? StaticImage(url: URL(fileURLWithPath: candidate), allowsStaticHEIC: true).data) == data
        } ?? path
    }

    private func original(at url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any],
                          desktop: Int) throws -> DesktopWallpapers.Original {
        guard let image = try? StaticImage(url: url, allowsStaticHEIC: true) else {
            throw IntegrationFailure.blocked(
                "Desktop \(desktop) shows a moving or system wallpaper, which A-Worthy cannot put back. " +
                "Choose a still picture for it in System Settings › Wallpaper, then open the desktop again."
            )
        }
        return DesktopWallpapers.Original(
            path: Self.path(url), copy: Self.path(try retain(image)),
            options: try JSONEncoder().encode(WallpaperOptions(options))
        )
    }

    /// Prefers the file macOS used before. Falls back to the kept copy when that file moved or changed.
    private func restorable(
        _ original: DesktopWallpapers.Original, desktop: Int
    ) throws -> (url: URL, options: [NSWorkspace.DesktopImageOptionKey: Any]) {
        var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
        if let saved = original.options {
            options = try JSONDecoder().decode(WallpaperOptions.self, from: saved).values()
        }
        let first = URL(fileURLWithPath: original.path)
        let kept = original.copy.map { URL(fileURLWithPath: $0) }
        let keptData = kept.flatMap { try? StaticImage(url: $0, allowsStaticHEIC: true).data }
        if let data = try? StaticImage(url: first, allowsStaticHEIC: true).data, keptData == nil || keptData == data {
            return (first, options)
        }
        guard let kept, keptData != nil else {
            throw IntegrationFailure.blocked(
                "The earlier picture for Desktop \(desktop) is no longer available. " +
                "Choose a picture for it in System Settings › Wallpaper."
            )
        }
        return (kept, options)
    }

    private func retain(_ image: StaticImage) throws -> URL {
        try FileManager.default.createDirectory(
            at: mediaDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let name = SHA256.hash(data: image.data).map { String(format: "%02x", $0) }.joined()
        let url = mediaDirectory.appendingPathComponent(name).appendingPathExtension(image.fileExtension)
        if (try? StaticImage(url: url, allowsStaticHEIC: true).data) != image.data {
            try image.data.write(to: url, options: .atomic)
        }
        return url
    }

    private func save(_ next: DesktopWallpapers) throws {
        guard next != settings else { return }
        guard !storageBlocked else { throw IntegrationFailure.blocked(Self.unreadable) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try encoder.encode(next).write(to: storageURL, options: .atomic)
        settings = next
        onChange?()
    }
}
