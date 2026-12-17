// Run from the NativeInbox folder. Only PNGs with known names are imported.
// A checkout without the private artwork can still exercise the complete delivery path.
import AppKit

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
let catalog = "Inbox/Resources/Assets.xcassets"
let options = CommandLine.arguments.dropFirst()
guard options.count <= 1, fm.fileExists(atPath: catalog + "/Contents.json") else {
  fputs(
    "Usage from NativeInbox: swift Tools/PrepareArtwork.swift [unpacked-inbox-project]\n", stderr)
  exit(2)
}
let kit = options.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
let sources = [
  "whatsapp", "telegram", "messages", "mail", "facebook", "instagram", "chatgpt", "claude",
  "rednote",
]

func sample(_ label: String, _ size: Int) throws -> Data {
  guard
    let context = CGContext(
      data: nil, width: size, height: size, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else { throw CocoaError(.fileWriteUnknown) }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
  let side = CGFloat(size)
  let index = sources.firstIndex(of: label)
  let color = index.map {
    NSColor(hue: CGFloat($0) / CGFloat(sources.count), saturation: 0.25, brightness: 1, alpha: 1)
  }
  (color ?? NSColor(srgbRed: 1, green: 0.85, blue: 0.32, alpha: 1)).setFill()
  NSRect(x: 0, y: 0, width: side, height: side).fill()
  let letters = (index == nil ? "AW" : label.prefix(2).uppercased()) as NSString
  let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: side * 0.48, weight: .heavy),
    .foregroundColor: NSColor(srgbRed: 0.09, green: 0.16, blue: 0.28, alpha: 1),
  ]
  let text = letters.size(withAttributes: attributes)
  letters.draw(
    at: NSPoint(x: (side - text.width) / 2, y: (side - text.height) / 2),
    withAttributes: attributes)
  guard let image = context.makeImage(),
    let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  else { throw CocoaError(.fileWriteUnknown) }
  return png
}

var pending = [String: Data]()
func prepare(_ path: String, _ name: String, _ size: Int) throws {
  if let kit {
    let data = try Data(contentsOf: kit.appendingPathComponent(path))
    guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
      let image = NSBitmapImageRep(data: data), image.pixelsWide == size, image.pixelsHigh == size
    else {
      throw NSError(
        domain: "Artwork", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid PNG at " + path])
    }
    pending[path] = data
  } else if !fm.fileExists(atPath: path) {
    pending[path] = try sample(name, size)
  }
}

do {
  try prepare("\(catalog)/AppIcon.appiconset/AppIcon.png", "bell", 1024)
  for name in sources + ["bell"] {
    for scale in 1...3 {
      let suffix = scale == 1 ? "" : "@\(scale)x"
      let image = "\(name).imageset/\(name)\(suffix).png"
      let path = "\(catalog)/\(image)"
      try prepare(path, name, (name == "bell" ? 160 : 104) * scale)
      if name == "bell" {
        try prepare("Widget/Assets.xcassets/\(image)", name, 160 * scale)
      } else if scale == 2 {
        let dest = "Inbox/Resources/NotificationArt/\(name).png"
        if kit != nil || !fm.fileExists(atPath: dest) {
          pending[dest] = try pending[path] ?? Data(contentsOf: root.appendingPathComponent(path))
        }
      }
    }
  }
  // Validate the whole kit before changing any existing artwork.
  try fm.createDirectory(
    atPath: "Inbox/Resources/NotificationArt", withIntermediateDirectories: true)
  for (path, data) in pending {
    try data.write(to: root.appendingPathComponent(path), options: .atomic)
  }
  if !pending.isEmpty {
    print(
      kit == nil
        ? "Prepared local sample artwork." : "Imported app, widget and notification artwork.")
  }
} catch {
  fputs("Could not prepare Inbox artwork. \(error.localizedDescription)\n", stderr)
  exit(1)
}
