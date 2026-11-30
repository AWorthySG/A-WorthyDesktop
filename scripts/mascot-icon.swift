import AppKit
// Usage: icon <input> <output.png> <captionShare>
// Clears the white background connected to the edges, crops away the bottom `captionShare` of the
// artwork (the printed caption), trims, and writes a square 256 px PNG.
let a = CommandLine.arguments
let cut = Double(a[3])!
let top = a.count > 4 ? Double(a[4])! : 0
guard let src = NSImage(contentsOfFile: a[1]), let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("read") }
let w = cg.width, h = cg.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
func light(_ i: Int) -> Bool { px[i*4+3] < 30 || (px[i*4] > 232 && px[i*4+1] > 232 && px[i*4+2] > 232) }
var seen = [Bool](repeating: false, count: w * h); var stack: [Int] = []
for x in 0..<w { stack += [x, (h-1)*w + x] }; for y in 0..<h { stack += [y*w, y*w + w-1] }
while let i = stack.popLast() {
    if seen[i] || !light(i) { continue }
    seen[i] = true; px[i*4] = 0; px[i*4+1] = 0; px[i*4+2] = 0; px[i*4+3] = 0
    let x = i % w, y = i / w
    if x > 0 { stack.append(i-1) }; if x < w-1 { stack.append(i+1) }
    if y > 0 { stack.append(i-w) }; if y < h-1 { stack.append(i+w) }
}
func bbox(maxRow: Int, minRow: Int = 0) -> (Int, Int, Int, Int) {
    var x0 = w, x1 = 0, y0 = h, y1 = 0
    for y in minRow..<maxRow { for x in 0..<w where px[(y*w+x)*4+3] > 40 { x0 = min(x0,x); x1 = max(x1,x); y0 = min(y0,y); y1 = max(y1,y) } }
    return (x0, y0, x1, y1)
}
let all = bbox(maxRow: h)   // memory rows are top-down
let limit = all.1 + Int(Double(all.3 - all.1) * (1 - cut))
let b = bbox(maxRow: limit, minRow: all.1 + Int(Double(all.3 - all.1) * top))
let full = ctx.makeImage()!
let side = max(b.2 - b.0, b.3 - b.1) + 8
let crop = full.cropping(to: CGRect(x: b.0, y: b.1, width: b.2 - b.0 + 1, height: b.3 - b.1 + 1))!
let out = NSImage(size: NSSize(width: 256, height: 256)); out.lockFocus()
let scale = 256.0 / Double(side)
let dw = Double(crop.width) * scale, dh = Double(crop.height) * scale
NSGraphicsContext.current?.imageInterpolation = .high
NSImage(cgImage: crop, size: .zero).draw(in: NSRect(x: (256-dw)/2, y: (256-dh)/2, width: dw, height: dh))
out.unlockFocus()
try! NSBitmapImageRep(data: out.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
