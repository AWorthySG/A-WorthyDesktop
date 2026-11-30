import AppKit
import CoreGraphics
import Darwin
import DesktopCore
import Foundation
import ImageIO

/// Applies an icon to a selected ordinary local folder with a captured default icon.
@MainActor
public final class FolderIconAdapter: SurfaceAdapter {
    public static let kind = "folder-icon"
    private let allowedRoot: URL
    private let workspace = NSWorkspace.shared
    private static let canonicalSize = 128

    public init() {
        allowedRoot = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
    }

    init(allowedRoot: URL) {
        self.allowedRoot = allowedRoot.resolvingSymlinksInPath()
    }

    public func makeChange(folder: URL, imageAt url: URL) throws -> DesktopChange {
        let identity = try identify(folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = try encoder.encode(identity)
        let target = DesktopTarget(kind: Self.kind, identifier: encoded.base64EncodedString())
        guard try capture(target) == nil else {
            throw IntegrationFailure.blocked("Restore the previous icon first, or choose a folder that uses its default icon.")
        }
        let image = try StaticImage(url: url)
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.canonicalSize
        ]
        guard let pixels = CGImageSourceCreateThumbnailAtIndex(
            image.source, 0, thumbnailOptions as CFDictionary
        ) else { throw IntegrationFailure.invalidImage }
        return DesktopChange(target: target, desired: try canonicalPNG(pixels), precondition: .unchanged(nil))
    }

    public func capture(_ target: DesktopTarget) throws -> Data? {
        let folder = try confirmedFolder(for: target)
        guard let icon = try customIcon(for: folder) else { return nil }
        // IconServices can otherwise choose a Retina representation and resample its edges.
        let canonical = icon.representations.first {
            $0.pixelsWide == Self.canonicalSize && $0.pixelsHigh == Self.canonicalSize
        }
        let renderSource: NSImage
        if let canonical {
            renderSource = NSImage(size: canonical.size)
            renderSource.addRepresentation(canonical)
        } else {
            renderSource = icon
        }
        let size = canonical?.size ?? NSSize(width: Self.canonicalSize, height: Self.canonicalSize)
        var rect = CGRect(origin: .zero, size: size)
        guard let pixels = renderSource.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw IntegrationFailure.invalidSnapshot
        }
        return try canonicalPNG(pixels)
    }

    public func validate(_ state: Data?, for target: DesktopTarget) throws {
        _ = try confirmedFolder(for: target)
        if let state {
            let image = try StaticImage(data: state)
            guard image.fileExtension == "png",
                  let representation = CGImageSourceCreateImageAtIndex(image.source, 0, nil),
                  representation.width == Self.canonicalSize, representation.height == Self.canonicalSize else {
                throw IntegrationFailure.invalidSnapshot
            }
        }
    }

    public func write(_ state: Data?, to target: DesktopTarget) throws {
        try validate(state, for: target)
        let folder = try confirmedFolder(for: target)
        let icon: NSImage?
        if let state {
            guard let image = NSImage(data: state) else { throw IntegrationFailure.invalidSnapshot }
            image.size = NSSize(width: Self.canonicalSize, height: Self.canonicalSize)
            icon = image
        } else {
            icon = nil
        }
        guard workspace.setIcon(icon, forFile: folder.path, options: []) else {
            throw IntegrationFailure.failedWrite("Finder could not update the selected folder icon.")
        }
    }

    public func matches(_ actual: Data?, expected: Data?, for target: DesktopTarget) -> Bool {
        if actual == expected { return true }
        guard let actual, let expected,
              let actualPixels = try? pixelBuffer(for: actual), let expectedPixels = try? pixelBuffer(for: expected)
        else { return false }
        return actualPixels == expectedPixels
    }

    private func customIcon(for folder: URL) throws -> NSImage? {
        let values = try folder.resourceValues(forKeys: [.customIconKey, .effectiveIconKey])
        if let icon = values.customIcon { return icon }

        // Some macOS releases only expose a newly applied folder icon as the effective icon.
        // Require both the Finder flag and its conventional icon resource before using it.
        var metadata = [UInt8](repeating: 0, count: 32)
        let size = getxattr(folder.path, "com.apple.FinderInfo", &metadata, metadata.count, 0, XATTR_NOFOLLOW)
        guard (size == -1 && errno == ENOATTR) || size == metadata.count else {
            throw IntegrationFailure.invalidSnapshot
        }
        // The Finder.h FolderInfo record stores kHasCustomIcon in its big-endian flags at byte 8.
        let flags = (UInt16(metadata[8]) << 8) | UInt16(metadata[9])
        let hasCustomIcon = (flags & 0x0400) != 0
        var iconFile = stat()
        let path = folder.appendingPathComponent("Icon\r").path
        let status = lstat(path, &iconFile)
        if !hasCustomIcon, status != 0, errno == ENOENT { return nil }
        guard hasCustomIcon, status == 0, iconFile.st_mode & S_IFMT == S_IFREG,
              iconFile.st_uid == getuid(),
              getxattr(path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW) > 0,
              let icon = values.effectiveIcon as? NSImage else {
            throw IntegrationFailure.blocked("The folder has an existing Finder icon file that cannot be safely replaced.")
        }
        return icon
    }

    private func confirmedFolder(for target: DesktopTarget) throws -> URL {
        guard target.kind == Self.kind, let encoded = Data(base64Encoded: target.identifier),
              !encoded.isEmpty, encoded.count <= 16_384,
              let captured = try? JSONDecoder().decode(FolderIdentity.self, from: encoded) else {
            throw IntegrationFailure.invalidSnapshot
        }
        let url = URL(fileURLWithPath: captured.path, isDirectory: true)
        guard try identify(url) == captured else {
            throw IntegrationFailure.blocked("The selected folder moved or was replaced. Its recovery remains pending.")
        }
        return url
    }

    private func identify(_ url: URL) throws -> FolderIdentity {
        let standardized = url.standardizedFileURL
        let resolved = standardized.resolvingSymlinksInPath()
        let relative = Array(resolved.pathComponents.dropFirst(allowedRoot.pathComponents.count))
        guard url.isFileURL, standardized.path == resolved.path,
              resolved.pathComponents.starts(with: allowedRoot.pathComponents),
              !relative.isEmpty, relative.allSatisfy({ !$0.hasPrefix(".") }),
              let top = relative.first, !["Applications", "Library", "System"].contains(top) else {
            throw IntegrationFailure.blocked("Choose an ordinary folder inside your home folder.")
        }

        var descendant = allowedRoot
        for component in relative {
            descendant.appendPathComponent(component, isDirectory: true)
            guard !workspace.isFilePackage(atPath: descendant.path) else {
                throw IntegrationFailure.blocked("Choose a folder outside application and document packages.")
            }
        }
        let values = try resolved.resourceValues(forKeys: [
            .isDirectoryKey, .isWritableKey, .isPackageKey, .volumeIsLocalKey, .volumeUUIDStringKey
        ])
        var info = stat()
        guard values.isDirectory == true, values.isWritable == true, values.isPackage != true,
              values.volumeIsLocal == true, let volumeID = values.volumeUUIDString,
              lstat(resolved.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid() else {
            throw IntegrationFailure.blocked("Choose an identifiable local folder that you own and can edit.")
        }
        return FolderIdentity(
            path: resolved.path, volume: volumeID, inode: info.st_ino,
            birthSeconds: Int64(info.st_birthtimespec.tv_sec),
            birthNanoseconds: Int64(info.st_birthtimespec.tv_nsec)
        )
    }

    private func canonicalPNG(_ image: CGImage) throws -> Data {
        let context = try pixelContext()
        let size = CGFloat(Self.canonicalSize)
        let scale = min(size / CGFloat(image.width), size / CGFloat(image.height))
        let width = CGFloat(image.width) * scale
        let height = CGFloat(image.height) * scale
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
        guard let result = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else {
            throw IntegrationFailure.invalidImage
        }
        return data
    }

    private func pixelBuffer(for data: Data) throws -> Data {
        let image = try StaticImage(data: data)
        let context = try pixelContext()
        let size = Self.canonicalSize
        guard let decoded = CGImageSourceCreateImageAtIndex(image.source, 0, nil),
              decoded.width == size, decoded.height == size, let bytes = context.data else {
            throw IntegrationFailure.invalidSnapshot
        }
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: size, height: size))
        return Data(bytes: bytes, count: context.bytesPerRow * size)
    }

    private func pixelContext() throws -> CGContext {
        let size = Self.canonicalSize
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { throw IntegrationFailure.invalidImage }
        context.clear(CGRect(x: 0, y: 0, width: size, height: size))
        return context
    }
}

private struct FolderIdentity: Codable, Equatable {
    let path: String
    let volume: String
    let inode: UInt64
    let birthSeconds: Int64
    let birthNanoseconds: Int64
}
