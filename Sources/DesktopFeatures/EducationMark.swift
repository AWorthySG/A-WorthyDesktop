import AppKit

/// The strip can appear before the theme manager opens, particularly at login.
/// Use the same caption-free artwork for that first frame and for previews.
@MainActor
enum EducationMark {
    static let bundled = load(from: Bundle.main.resourceURL)

    static func load(from resources: URL?) -> NSImage {
        if let url = resources?.appending(path: "Theme/assets/logo-mark.png"),
           let image = NSImage(contentsOf: url), image.isValid {
            return template(image)
        }
        // Builds without the private theme retain the arch, cross and smile.
        return NSImage(size: NSSize(width: 10, height: 24), flipped: true) { _ in
            let outline = NSBezierPath()
            outline.lineWidth = 1.6
            outline.lineCapStyle = .round
            outline.move(to: .init(x: 1, y: 23))
            outline.line(to: .init(x: 1, y: 7))
            outline.curve(to: .init(x: 9, y: 7), controlPoint1: .init(x: 1, y: -1),
                          controlPoint2: .init(x: 9, y: -1))
            outline.line(to: .init(x: 9, y: 23))
            NSColor.black.setStroke()
            outline.stroke()

            let face = NSBezierPath()
            face.lineWidth = 1
            face.lineCapStyle = .round
            face.move(to: .init(x: 3.7, y: 4.4))
            face.line(to: .init(x: 6.3, y: 4.4))
            face.move(to: .init(x: 5, y: 3.1))
            face.line(to: .init(x: 5, y: 5.7))
            face.move(to: .init(x: 1, y: 8))
            face.curve(to: .init(x: 9, y: 8), controlPoint1: .init(x: 3, y: 9.5),
                       controlPoint2: .init(x: 7, y: 9.5))
            face.stroke()
            return true
        }
    }

    /// The transparent mark was designed for large surfaces. Composite the
    /// same silhouette at small sizes so its fine lines survive downsampling.
    static func template(_ source: NSImage) -> NSImage {
        let image = NSImage(size: source.size, flipped: false) { rect in
            for _ in 0..<3 {
                source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    static func statusIcon(for mark: NSImage?) -> NSImage {
        let source = mark ?? bundled
        let scale = 19 / max(source.size.width, source.size.height, 1)
        let size = NSSize(width: source.size.width * scale, height: source.size.height * scale)
        let image = NSImage(size: size, flipped: false) { rect in
            source.draw(in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "A-Worthy Desktop"
        return image
    }
}
