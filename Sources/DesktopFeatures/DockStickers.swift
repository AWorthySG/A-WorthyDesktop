import AppKit
import DesktopCore
import ImageIO

/// The optional private pack contains just the artwork. DockTile still draws its own
/// captions, app status, keyboard affordances and badges.
@MainActor
final class DockStickers {
    static let shared = DockStickers(directory: Bundle.main.resourceURL?
        .appending(path: "Theme/assets/dock", directoryHint: .isDirectory))

    // Only resolve names from the app's catalogue. Never treat a pin's title as a path.
    static let labels = Set(WorkspaceTool.allCases.map(\.rawValue))
        .union(QuickApps.catalogue.map(\.name))
        .union(["Shitbox", "More", "Settings", "Bin", "Downloads"])

    private let directory: URL?
    private var images: [String: NSImage] = [:]
    private var missing = Set<String>()

    init(directory: URL?) { self.directory = directory }

    static func filename(for label: String) -> String? {
        guard labels.contains(label) else { return nil }
        return label.lowercased().replacingOccurrences(of: " ", with: "-") + ".png"
    }

    subscript(label: String) -> NSImage? {
        if let image = images[label] { return image }
        guard !missing.contains(label), let directory, let file = Self.filename(for: label) else { return nil }
        guard let image = Self.load(directory.appending(path: file)) else {
            missing.insert(label)
            return nil
        }
        images[label] = image
        return image
    }

    private static func load(_ file: URL) -> NSImage? {
        // The largest tile at 2x with magnification needs fewer than 256 pixels.
        // Decode once at display resolution instead of retaining full-size originals.
        let side = 256
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              bitmap.width == bitmap.height,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The original Claude and ChatGPT stickers have a 7% transparent safety margin.
        // Clip stray pixels beyond the common rounded tile, keeping the sticker rim inside.
        let canvas = CGRect(x: 0, y: 0, width: side, height: side)
        let tile = canvas.insetBy(dx: 17, dy: 17)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 48, cornerHeight: 48, transform: nil))
        context.clip()
        context.draw(bitmap, in: canvas)
        guard let icon = context.makeImage() else { return nil }
        return NSImage(cgImage: icon, size: canvas.size)
    }
}
