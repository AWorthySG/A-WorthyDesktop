import AppKit

/// Render only. Packaging checks the private mark without changing the live pointer.
@main struct CheckLogo {
  static func main() throws {
    let logo = URL(fileURLWithPath: CommandLine.arguments[1])
    let shape = try CursorShape.education(from: logo)
    guard shape.tip == CGPoint(x: 6, y: 5), shape.size == CGSize(width: 46, height: 46),
      shape.pngs.count == 3
    else { throw Problem("Unexpected Education Logo size or click point.") }

    for (data, scale) in zip(shape.pngs, [1, 2, 4]) {
      guard let image = NSBitmapImageRep(data: data), image.pixelsWide == 46 * scale,
        image.pixelsHigh == 46 * scale,
        let tip = image.colorAt(x: 6 * scale, y: 5 * scale), tip.alphaComponent > 0.9,
        let outside = image.colorAt(x: 2 * scale, y: 38 * scale), outside.alphaComponent == 0
      else { throw Problem("Invalid click point or outer transparency at \(scale)×.") }

      for (x, y) in [(12, 14), (18, 25), (23, 34)] {
        guard let color = image.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB),
          color.alphaComponent > 0.99, color.redComponent > 0.94,
          (0.85...0.94).contains(color.greenComponent), (0.78...0.88).contains(color.blueComponent),
          (0.04...0.095).contains(color.greenComponent - color.blueComponent)
        else { throw Problem("Missing peach ivory fill at \(scale)×.") }
      }
    }
  }
}
