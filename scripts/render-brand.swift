import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let assets = root.appendingPathComponent("assets", isDirectory: true)
let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("theme.json"))) as! [String: Any]
let logo = NSImage(contentsOf: assets.appendingPathComponent("brand-mark.jpeg"))!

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

for mode in ["light", "dark"] {
    let palette = (manifest[mode] as! [String: [String: String]])["colors"]!
    let background = color(palette["bg"]!)
    let navy = color("#22304A")
    let paper = color("#FAF6EE")
    let ochre = color("#F5B941")
    let rust = color("#C0392B")
    let dark = mode == "dark"
    let outline = dark ? paper.withAlphaComponent(0.45) : navy

    try draw(3072, 1996, to: assets.appendingPathComponent("wallpaper-\(mode).png")) { context in
        context.setFillColor(background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 3072, height: 1996))
        context.setFillColor((dark ? paper : navy).withAlphaComponent(dark ? 0.14 : 0.17).cgColor)
        for y in stride(from: 22, to: 1996, by: 36) {
            for x in stride(from: 22, to: 3072, by: 36) {
                context.fillEllipse(in: CGRect(x: x, y: y, width: 3, height: 3))
            }
        }
        rounded(CGRect(x: 1134, y: 542, width: 850, height: 850), radius: 110,
                fill: (dark ? NSColor.black : navy).withAlphaComponent(0.25))
        rounded(CGRect(x: 1111, y: 566, width: 850, height: 850), radius: 110,
                fill: .white, stroke: outline, line: 6)
        logo.draw(in: CGRect(x: 1189, y: 644, width: 694, height: 694))
        sparkle(CGPoint(x: 1031, y: 747), 36, rust)
        sparkle(CGPoint(x: 2045, y: 1283), 52, ochre)
        sparkle(CGPoint(x: 2143, y: 1175), 20, dark ? paper : navy)
    }

    try draw(512, 512, to: assets.appendingPathComponent("folder-\(mode).png")) { _ in
        rounded(CGRect(x: 49, y: 102, width: 423, height: 270), radius: 39,
                fill: (dark ? NSColor.black : navy).withAlphaComponent(0.27))
        rounded(CGRect(x: 39, y: 121, width: 422, height: 251), radius: 37,
                fill: dark ? color("#66352D") : color("#F5CD98"), stroke: navy, line: 8)
        rounded(CGRect(x: 41, y: 323, width: 174, height: 77), radius: 27,
                fill: dark ? color("#66352D") : color("#F5CD98"), stroke: navy, line: 8)
        rounded(CGRect(x: 39, y: 121, width: 422, height: 221), radius: 37,
                fill: dark ? color("#362929") : color("#FFF0EE"), stroke: dark ? ochre : navy, line: 8)
        sparkle(CGPoint(x: 256, y: 231), 62, dark ? ochre : rust)
    }
}

try draw(256, 256, to: assets.appendingPathComponent("brand-badge.png")) { _ in
    NSColor.white.setFill()
    NSBezierPath(rect: CGRect(x: 0, y: 0, width: 256, height: 256)).fill()
    logo.draw(in: CGRect(x: 12, y: 16, width: 232, height: 224),
              from: CGRect(x: 68, y: 117, width: 275, height: 266),
              operation: .sourceOver, fraction: 1)
}

try draw(1024, 1024, to: root.appendingPathComponent("app-icon.png")) { _ in
    let navy = color("#22304A")
    rounded(CGRect(x: 69, y: 48, width: 885, height: 885), radius: 201, fill: navy.withAlphaComponent(0.28))
    rounded(CGRect(x: 57, y: 71, width: 885, height: 885), radius: 201, fill: .white, stroke: navy, line: 12)
    logo.draw(in: CGRect(x: 146, y: 160, width: 707, height: 707))
}
