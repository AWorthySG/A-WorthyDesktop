import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Usage: logo <input> <outdir>. Removes the white background (unmultiplying white) and
// writes logo-mark.png (the mark alone) and logo-watermark.png (mark + caption), tightly cropped.
let args = CommandLine.arguments
guard args.count == 3, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("bad input") }
let w = image.width, h = image.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
// Unmultiply white: alpha = 1 - min channel; premultiplied colour = c - (1 - alpha).
for i in stride(from: 0, to: px.count, by: 4) {
    let m = min(px[i], px[i + 1], px[i + 2])
    var a = 255 - Int(m)
    if a < 14 { a = 0 }                     // drop JPEG noise in the white field
    for c in 0..<3 { px[i + c] = UInt8(max(0, Int(px[i + c]) - Int(m))) }
    if a == 0 { px[i] = 0; px[i + 1] = 0; px[i + 2] = 0 }
    px[i + 3] = UInt8(a)
}
// Column profile (rows are top-down in memory) to find the gap between mark and caption.
func opaque(_ x: Int, _ y: Int) -> Bool { px[(y * w + x) * 4 + 3] > 40 }
var cols = [Int](repeating: 0, count: w)
var minY = h, maxY = 0
for y in 0..<h { for x in 0..<w where opaque(x, y) { cols[x] += 1; minY = min(minY, y); maxY = max(maxY, y) } }
let used = cols.indices.filter { cols[$0] > 0 }
guard let minX = used.first, let maxX = used.last else { fatalError("empty") }
// The mark is the first run of columns; the caption starts after the first gap wider than 8 px.
var markEnd = minX, gap = 0
for x in minX...maxX {
    if cols[x] > 0 { if gap > 8 { break }; markEnd = x; gap = 0 } else { gap += 1 }
}
func bounds(_ x0: Int, _ x1: Int) -> CGRect {
    var y0 = h, y1 = 0
    for y in 0..<h { for x in x0...x1 where opaque(x, y) { y0 = min(y0, y); y1 = max(y1, y) } }
    return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1).insetBy(dx: -6, dy: -6)
}
let full = ctx.makeImage()!
func write(_ rect: CGRect, _ name: String) {
    let r = rect.intersection(CGRect(x: 0, y: 0, width: w, height: h))
    let crop = full.cropping(to: r)!
    let url = URL(fileURLWithPath: args[2]).appending(path: name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, crop, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("write") }
    print(name, Int(r.width), "x", Int(r.height))
}
write(bounds(minX, markEnd), "logo-mark.png")
write(bounds(minX, maxX), "logo-watermark.png")
