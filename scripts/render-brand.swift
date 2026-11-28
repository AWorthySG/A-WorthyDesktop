import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let assets = root.appendingPathComponent("assets", isDirectory: true)
let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("theme.json"))) as! [String: Any]
func source(_ filename: String) throws -> NSImage {
    let url = assets.appendingPathComponent(filename)
    guard let image = NSImage(contentsOf: url) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
    }
    return image
}

let reading = try source("sticker-reading.webp")
let cheer = try source("sticker-cheer.webp")
let dad = try source("sticker-dad.webp")
let celebrate = try source("sticker-celebrate.jpg")
let home = try source("mascot-home.webp")
let documents = try source("mascot-documents.webp")

func color(_ hex: String) -> NSColor {
    let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16)!
    return NSColor(srgbRed: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
                   blue: Double(value & 255) / 255, alpha: 1)
}

func draw(_ width: Int, _ height: Int, to url: URL, action: (CGContext) -> Void) throws {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    action(context)
    NSGraphicsContext.restoreGraphicsState()
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: url, options: .atomic)
}

func rounded(_ rect: CGRect, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, line: CGFloat = 3) {
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill()
    shape.fill()
    if let stroke {
        stroke.setStroke()
        shape.lineWidth = line
        shape.stroke()
    }
}

func sparkle(_ point: CGPoint, _ radius: CGFloat, _ fill: NSColor) {
    let path = NSBezierPath()
    for index in 0..<8 {
        let angle = CGFloat(index) * .pi / 4
        let length = index.isMultiple(of: 2) ? radius : radius * 0.25
        let p = CGPoint(x: point.x + cos(angle) * length, y: point.y + sin(angle) * length)
        if index == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close()
    fill.setFill()
    path.fill()
}

func drawSticker(
    _ image: NSImage,
    in rect: CGRect,
    angle: CGFloat,
    framed: Bool,
    on context: CGContext
) {
    context.saveGState()
    context.translateBy(x: rect.midX, y: rect.midY)
    context.rotate(by: angle * .pi / 180)
    context.interpolationQuality = .high
    let bounds = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
    if framed {
        context.setShadow(offset: CGSize(width: 12, height: -20), blur: 35,
                          color: NSColor.black.withAlphaComponent(0.30).cgColor)
        rounded(bounds.insetBy(dx: -30, dy: -30), radius: 77, fill: .white)
        context.setShadow(offset: .zero, blur: 0, color: nil)
    } else {
        context.setShadow(offset: CGSize(width: 11, height: -20), blur: 23,
                          color: NSColor.black.withAlphaComponent(0.20).cgColor)
    }
    image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1,
               respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    context.restoreGState()
}

let navy = color("#22304A")
let paper = color("#FAF6EE")
let ochre = color("#F5B941")
let rust = color("#C0392B")

for mode in ["light", "dark"] {
    let palette = (manifest[mode] as! [String: [String: String]])["colors"]!
    let background = color(palette["bg"]!)
    let dark = mode == "dark"
    let wallpaper = assets.appendingPathComponent("wallpaper-\(mode).png")

    try draw(3072, 1996, to: wallpaper) { context in
        context.setFillColor(background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 3072, height: 1996))
        context.setFillColor((dark ? paper : navy).withAlphaComponent(dark ? 0.15 : 0.20).cgColor)
        for y in stride(from: 22, to: 1996, by: 36) {
            for x in stride(from: 22, to: 3072, by: 36) {
                context.fillEllipse(in: CGRect(x: x, y: y, width: 4, height: 4))
            }
        }

        let backing = dark ? color("#282841") : color("#E4EDF3")
        context.setFillColor(backing.cgColor)
        context.fillEllipse(in: CGRect(x: 715, y: 453, width: 1135, height: 1135))
        let accent = dark ? color("#472D2D") : color("#F8E6BE")
        context.setFillColor(accent.cgColor)
        context.fillEllipse(in: CGRect(x: 1425, y: 526, width: 922, height: 922))

        if dark {
            drawSticker(dad, in: CGRect(x: 756, y: 540, width: 890, height: 890),
                        angle: 7, framed: false, on: context)
            drawSticker(celebrate, in: CGRect(x: 1604, y: 650, width: 635, height: 635),
                        angle: -8, framed: true, on: context)
        } else {
            drawSticker(reading, in: CGRect(x: 710, y: 545, width: 940, height: 940),
                        angle: 7, framed: false, on: context)
            drawSticker(cheer, in: CGRect(x: 1560, y: 574, width: 806, height: 806),
                        angle: -8, framed: false, on: context)
        }

        sparkle(CGPoint(x: 661, y: 1238), 49, ochre)
        sparkle(CGPoint(x: 1316, y: 1435), 24, dark ? paper : navy)
        sparkle(CGPoint(x: 1495, y: 1319), 48, ochre)
        sparkle(CGPoint(x: 2063, y: 522), 25, dark ? paper : rust)
        sparkle(CGPoint(x: 2379, y: 1155), 44, dark ? ochre : rust)
        sparkle(CGPoint(x: 2455, y: 1065), 18, ochre)
    }

    let folder = assets.appendingPathComponent("folder-\(mode).png")
    try draw(512, 512, to: folder) { context in
        context.interpolationQuality = .high
        let back = dark ? color("#66352D") : color("#F5CD98")
        let front = dark ? color("#362929") : color("#FFF0EE")
        rounded(CGRect(x: 49, y: 102, width: 423, height: 270), radius: 39,
                fill: (dark ? NSColor.black : navy).withAlphaComponent(0.27))
        rounded(CGRect(x: 39, y: 121, width: 422, height: 251), radius: 37,
                fill: back, stroke: navy, line: 8)
        rounded(CGRect(x: 41, y: 323, width: 174, height: 77), radius: 27,
                fill: back, stroke: navy, line: 8)
        rounded(CGRect(x: 39, y: 121, width: 422, height: 221), radius: 37,
                fill: front, stroke: dark ? ochre : navy, line: 8)
        documents.draw(in: CGRect(x: 171, y: 150, width: 162, height: 162))
    }
}

try draw(256, 256, to: assets.appendingPathComponent("launcher-icon.png")) { context in
    context.interpolationQuality = .high
    home.draw(in: CGRect(x: 8, y: 8, width: 240, height: 240))
}

try draw(256, 256, to: assets.appendingPathComponent("brand-badge.png")) { context in
    context.interpolationQuality = .high
    rounded(CGRect(x: 0, y: 0, width: 256, height: 256), radius: 53, fill: paper)
    home.draw(in: CGRect(x: 24, y: 24, width: 208, height: 208))
}

try draw(1024, 1024, to: root.appendingPathComponent("app-icon.png")) { context in
    context.interpolationQuality = .high
    rounded(CGRect(x: 69, y: 48, width: 885, height: 885), radius: 201, fill: navy.withAlphaComponent(0.28))
    rounded(CGRect(x: 57, y: 71, width: 885, height: 885), radius: 201, fill: paper, stroke: navy, line: 12)
    home.draw(in: CGRect(x: 165, y: 179, width: 661, height: 661))
}
