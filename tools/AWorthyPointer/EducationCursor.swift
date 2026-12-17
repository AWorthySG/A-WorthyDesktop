import AppKit
import ImageIO

struct EducationLayout {
  let side: Int
  let width, height, rim: CGFloat
  let anchor, tip: CGPoint

  // The click stays fixed to the upper-left curve as the mark grows.
  static let current = EducationLayout(
    side: 46, width: 16, height: 42, rim: 1.15,
    anchor: CGPoint(x: 10.95, y: 35.02), tip: CGPoint(x: 6, y: 5))
  // Recognise only known previous renderings when upgrading an active logo.
  static let previous = EducationLayout(
    side: 38, width: 13.5, height: 34.5, rim: 1,
    anchor: CGPoint(x: 9.1, y: 29.1), tip: CGPoint(x: 5, y: 4))
  static let first = EducationLayout(
    side: 32, width: 12, height: 29, rim: 0.87,
    anchor: CGPoint(x: 7.5, y: 24.9), tip: CGPoint(x: 4, y: 3))
}

enum EducationFill {
  case softPeach, sunshineYellow, peachIvory, yellowGold, honeyBeige, lightBeige, goldenBeige, peach, outline

  var color: CGColor? {
    switch self {
    case .softPeach:
      return CGColor(srgbRed: 254.0 / 255, green: 227.0 / 255, blue: 212.0 / 255, alpha: 1)
    case .sunshineYellow:
      return CGColor(srgbRed: 1, green: 232.0 / 255, blue: 36.0 / 255, alpha: 1)
    case .peachIvory:
      return CGColor(srgbRed: 253.0 / 255, green: 222.0 / 255, blue: 201.0 / 255, alpha: 1)
    case .yellowGold:
      return CGColor(srgbRed: 1, green: 196.0 / 255, blue: 46.0 / 255, alpha: 1)
    case .honeyBeige:
      return CGColor(srgbRed: 243.0 / 255, green: 213.0 / 255, blue: 150.0 / 255, alpha: 1)
    case .lightBeige:
      return CGColor(srgbRed: 246.0 / 255, green: 207.0 / 255, blue: 162.0 / 255, alpha: 1)
    case .goldenBeige:
      return CGColor(srgbRed: 224.0 / 255, green: 175.0 / 255, blue: 123.0 / 255, alpha: 1)
    case .peach: return CGColor(srgbRed: 1, green: 220.0 / 255, blue: 187.0 / 255, alpha: 1)
    case .outline: return nil
    }
  }
}

extension CursorShape {
  /// Use the same caption-free template as the A-Worthy launcher. The cursor
  /// draws it on a clear canvas with a narrow contrasting edge for dark apps.
  static func education(
    from url: URL?, layout: EducationLayout = .current,
    fill: EducationFill = .softPeach
  ) throws -> CursorShape {
    guard let url, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
      let mark = CGImageSourceCreateImageAtIndex(src, 0, nil)
    else { throw Problem("Missing A-Worthy Education mark.") }
    let side = layout.side
    let pixels = side * 4
    let tip = layout.tip
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let format = CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let canvas = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: format)
    else { throw Problem("Unable to create a pointer canvas.") }
    let targetHeight = layout.height
    let targetWidth = layout.width
    let box = CGRect(
      x: -targetWidth / 2, y: -180 * targetHeight / 232, width: targetWidth, height: targetHeight)
    canvas.scaleBy(x: 4, y: 4)
    canvas.translateBy(x: layout.anchor.x, y: layout.anchor.y)
    canvas.rotate(by: 28 * CGFloat.pi / 180)
    canvas.interpolationQuality = .high
    func draw(_ color: CGColor, x: CGFloat = 0, y: CGFloat = 0) {
      canvas.saveGState()
      let rect = box.offsetBy(dx: x, dy: y)
      canvas.clip(to: rect, mask: mark)
      canvas.setFillColor(color)
      canvas.fill(rect)
      canvas.restoreGState()
    }
    let light = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    let ink = CGColor(srgbRed: 0.055, green: 0.108, blue: 0.19, alpha: 1)
    let rim = layout.rim
    for i in 0..<16 {
      let theta = CGFloat(i) * CGFloat.pi / 8
      draw(light, x: rim * cos(theta), y: rim * sin(theta))
    }
    if let color = fill.color {
      // Follow the middle of each stroke in the 96 × 232 launcher mark.
      // Paint over the inner white rim, then restore the original ink above it.
      canvas.saveGState()
      canvas.translateBy(x: box.minX, y: box.maxY)
      canvas.scaleBy(x: box.width / 96, y: -box.height / 232)
      let body = CGMutablePath()
      body.move(to: CGPoint(x: 18, y: 218))
      body.addLine(to: CGPoint(x: 18, y: 67))
      body.addCurve(
        to: CGPoint(x: 50, y: 13), control1: CGPoint(x: 18, y: 34),
        control2: CGPoint(x: 29, y: 13))
      body.addCurve(
        to: CGPoint(x: 82, y: 67), control1: CGPoint(x: 72, y: 13),
        control2: CGPoint(x: 82, y: 34))
      body.addLine(to: CGPoint(x: 82, y: 218))
      body.addQuadCurve(to: CGPoint(x: 18, y: 218), control: CGPoint(x: 50, y: 228))
      body.closeSubpath()
      canvas.setLineJoin(.round)
      canvas.setLineWidth(2 * rim * 232 / box.height)
      canvas.setStrokeColor(light)
      canvas.setFillColor(color)
      canvas.addPath(body)
      canvas.strokePath()
      canvas.addPath(body)
      canvas.fillPath()
      canvas.restoreGState()
    }
    for _ in 0..<3 { draw(ink) }
    guard let img = canvas.makeImage(),
      let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]),
      let stream = CGImageSourceCreateWithData(data as CFData, nil)
    else { throw Problem("Could not compose the logo.") }
    let images = try [side, side * 2, pixels].map { width -> Data in
      let options =
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: width,
        ] as CFDictionary
      guard let cg = CGImageSourceCreateThumbnailAtIndex(stream, 0, options), cg.width == width,
        cg.height == width,
        let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
      else { throw Problem("Could not prepare the Education pointer.") }
      return png
    }
    return CursorShape(
      width: CGFloat(side), height: CGFloat(side), x: tip.x, y: tip.y, frames: 1, interval: 0,
      pngs: images)
  }
}
