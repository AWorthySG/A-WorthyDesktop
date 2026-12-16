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

      // Read the PNG's sRGB samples directly. colorAt can return calibrated RGB,
      // and converting that colour back to sRGB changes the channel values.
      guard image.colorSpace == .sRGB, image.bitsPerSample == 8,
        image.samplesPerPixel == 4, !image.bitmapFormat.contains(.alphaFirst)
      else { throw Problem("Expected an 8-bit sRGB RGBA image at \(scale)×.") }
      for (x, y) in [(16, 21), (18, 25), (23, 34)] {
        var pixel = [Int](repeating: 0, count: 4)
        image.getPixel(&pixel, atX: x * scale, y: y * scale)
        guard pixel == [254, 227, 212, 255]
        else { throw Problem("Expected #FEE3D4 at (\(x), \(y)) at \(scale)×.") }
      }
    }
  }
}
