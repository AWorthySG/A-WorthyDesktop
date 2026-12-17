import AppKit
import ImageIO

extension Registry {
  typealias SetShape =
    @convention(c) (
      UInt32, UnsafePointer<CChar>, Bool, Bool, CGSize, CGPoint, Int, Double, CFArray,
      UnsafeMutablePointer<Int32>
    ) -> Int32
  static let arrow = "com.apple.coregraphics.Arrow"

  func arrowShape() throws -> CursorShape {
    guard let raw = roleName(0), String(cString: raw) == Self.arrow else {
      throw Problem("The system arrow identifier has changed. Nothing was modified.")
    }
    return try snapshot(Self.arrow)
  }

  func samePair(as shape: CursorShape) throws -> Bool {
    try arrowShape().matches(shape) && snapshot(Self.arrow + "S").matches(shape)
  }

  func put(_ shape: CursorShape) throws {
    let write = try symbol("CGSRegisterCursorWithImages", SetShape.self)
    let images = try shape.pngs.map { png -> CGImage in
      guard let img = NSBitmapImageRep(data: png)?.cgImage else {
        throw Problem("The cursor could not be decoded.")
      }
      return img
    }
    guard !images.isEmpty, shape.frames == 1 else {
      throw Problem("Only static arrows are supported.")
    }
    // On this Mac the system switches between two names for the plain arrow.
    for key in [Self.arrow, Self.arrow + "S"] {
      var seed: Int32 = 0
      let status = key.withCString {
        write(
          connection, $0, true, true, shape.size, shape.tip, 1, shape.interval, images as CFArray,
          &seed)
      }
      guard status == 0 else { throw Problem("macOS rejected the pointer change (\(status)).") }
    }
  }
}

extension CursorShape {
  static func gold() throws -> CursorShape {
    guard let url = Bundle.main.url(forResource: "gold-nib-cursor", withExtension: "png"),
      let src = CGImageSourceCreateWithURL(url as CFURL, nil)
    else { throw Problem("The gold nib artwork is missing.") }
    let images = try [32, 64, 128].map { width -> Data in
      let options =
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: width,
        ] as CFDictionary
      guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options), cg.width == width,
        cg.height == width,
        let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
      else { throw Problem("Could not prepare the gold nib.") }
      return png
    }
    // The 128px asset's tip is near (25, 11). The nearest point on a 32pt canvas is (6, 3).
    return CursorShape(width: 32, height: 32, x: 6, y: 3, frames: 1, interval: 0, pngs: images)
  }

  func matches(_ other: Self) -> Bool {
    guard size == other.size, tip == other.tip, frames == other.frames,
      pngs.count == other.pngs.count
    else { return false }
    return zip(pngs, other.pngs).allSatisfy { imageMatches($0.0, $0.1) }
  }

  private func imageMatches(_ a: Data, _ b: Data) -> Bool {
    guard
      let left = NSBitmapImageRep(data: a), let right = NSBitmapImageRep(data: b),
      left.pixelsWide == right.pixelsWide, left.pixelsHigh == right.pixelsHigh
    else { return false }
    if a == b { return true }
    // Cursor services can round-trip PNGs through a different colour profile.
    var error = 0.0
    // Transparent padding must not dilute a change to the visible fill.
    var coverage = 0.0
    for y in 0..<left.pixelsHigh {
      for x in 0..<left.pixelsWide {
        guard let l = left.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
          let r = right.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
        else { return false }
        error += abs(l.alphaComponent - r.alphaComponent)
        error += abs(l.redComponent * l.alphaComponent - r.redComponent * r.alphaComponent)
        error += abs(l.greenComponent * l.alphaComponent - r.greenComponent * r.alphaComponent)
        error += abs(l.blueComponent * l.alphaComponent - r.blueComponent * r.alphaComponent)
        coverage += max(l.alphaComponent, r.alphaComponent)
      }
    }
    // Small tint changes on the 46-point logo must still trigger a replacement.
    let isLogo = width == CGFloat(EducationLayout.current.side) && tip == EducationLayout.current.tip
    return coverage > 0 && error / coverage < (isLogo ? 0.012 : 0.055)
  }
}

enum Style: String {
  case logo, gold
  var title: String { self == .logo ? "Education Logo" : "Gold Nib" }
  var click: String {
    self == .logo ? "The upper-left curve is the click point." : "The tip is the click point."
  }
}

struct PointerControl {
  let fs = FileManager.default
  let root = URL.applicationSupportDirectory.appendingPathComponent("A-Worthy Pointer")
  let agent = URL.homeDirectory.appendingPathComponent(
    "Library/LaunchAgents/sg.aworthy.pointer.plist")
  var backup: URL { root.appendingPathComponent("Original.plist") }
  var preference: URL { root.appendingPathComponent("Style.txt") }
  let registry: Registry
  let gold: CursorShape
  let logo: CursorShape
  let legacyLogos: [CursorShape]

  init() throws {
    registry = try Registry()
    gold = try .gold()
    let artwork = Bundle.main.url(forResource: "logo-mark", withExtension: "png")
    logo = try .education(from: artwork)
    legacyLogos =
      try [
        EducationFill.sunshineYellow, .peachIvory, .yellowGold, .honeyBeige, .lightBeige,
        .goldenBeige, .peach,
      ].map {
        try CursorShape.education(from: artwork, fill: $0)
      }
      + [EducationLayout.current, .previous, .first].map {
        try CursorShape.education(from: artwork, layout: $0, fill: .outline)
      }
  }

  func shape(_ style: Style) -> CursorShape { style == .logo ? logo : gold }
  func style(of shape: CursorShape) -> Style? {
    if shape.matches(logo) || legacyLogos.contains(where: shape.matches) { return .logo }
    if shape.matches(gold) { return .gold }
    return nil
  }
  func savedStyle() throws -> Style {
    // The first version only had Gold and no preferences file.
    if !fs.fileExists(atPath: preference.path) { return .gold }
    let value = try String(contentsOf: preference, encoding: .utf8).trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard let style = Style(rawValue: value) else {
      throw Problem("Choose a pointer again in A-Worthy Pointer.")
    }
    return style
  }
  func original() throws -> CursorShape {
    try PropertyListDecoder().decode(CursorShape.self, from: Data(contentsOf: backup))
  }

  func loginJob() throws -> Data {
    guard let binary = Bundle.main.executableURL else {
      throw Problem("Couldn't locate A-Worthy Pointer.")
    }
    let plist: [String: Any] = [
      "Label": "sg.aworthy.pointer", "ProgramArguments": [binary.path, "--login"],
      "AssociatedBundleIdentifiers": ["sg.aworthy.pointer"], "RunAtLoad": true,
      "LimitLoadToSessionType": "Aqua", "ProcessType": "Interactive",
    ]
    return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
  }

  func installLogin() throws {
    let data = try loginJob()
    try fs.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
    if fs.fileExists(atPath: agent.path) {
      guard try Data(contentsOf: agent) == data else {
        throw Problem("A different login item already uses this name.")
      }
      return
    }
    try data.write(to: agent, options: [.atomic])
  }

  func uninstallLogin() throws {
    if fs.fileExists(atPath: agent.path), try Data(contentsOf: agent) == loginJob() {
      try fs.removeItem(at: agent)
    }
  }

  func replace(_ wanted: CursorShape, previous: CursorShape) throws {
    if try registry.samePair(as: wanted) { return }
    do {
      try registry.put(wanted)
      guard try registry.samePair(as: wanted) else {
        throw Problem("The applied pointer did not match the expected image.")
      }
    } catch {
      try registry.put(previous)
      throw error
    }
  }

  func apply(_ requested: Style? = nil) throws {
    let login = requested == nil
    if login {
      guard fs.fileExists(atPath: agent.path), try Data(contentsOf: agent) == loginJob() else {
        return
      }
    }
    let next = try requested ?? savedStyle()
    let wanted = shape(next)
    let before = try registry.arrowShape()
    guard try registry.samePair(as: before) else {
      throw Problem("The system arrows differ. Nothing was changed.")
    }
    if !fs.fileExists(atPath: backup.path) {
      guard !login, style(of: before) == nil, before.frames == 1,
        before.pngs.allSatisfy({ NSBitmapImageRep(data: $0) != nil })
      else {
        throw Problem("The original arrow is unavailable. Nothing was changed.")
      }
      try fs.createDirectory(
        at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try PropertyListEncoder().encode(before).write(to: backup, options: .withoutOverwriting)
    }
    let saved = try original()
    guard style(of: saved) == nil, saved.frames == 1, !saved.pngs.isEmpty,
      saved.pngs.allSatisfy({ NSBitmapImageRep(data: $0) != nil })
    else { throw Problem("The original arrow backup is invalid.") }
    guard style(of: before) != nil || before.matches(saved) else {
      throw Problem("A different pointer is active. Its settings have been preserved.")
    }
    try replace(wanted, previous: before)
    guard !login else { return }
    let alreadyInstalled = fs.fileExists(atPath: agent.path)
    do {
      try installLogin()
      try Data((next.rawValue + "\n").utf8).write(to: preference, options: .atomic)
    } catch {
      if !alreadyInstalled { try? uninstallLogin() }
      try replace(before, previous: wanted)
      throw error
    }
  }

  func restore() throws {
    let current = try registry.arrowShape()
    let secondary = try registry.snapshot(Registry.arrow + "S")
    if style(of: current) != nil || style(of: secondary) != nil {
      let saved = try original()
      guard style(of: saved) == nil, style(of: current) != nil || current.matches(saved),
        style(of: secondary) != nil || secondary.matches(saved)
      else {
        throw Problem("A different pointer theme is active. Restore it first.")
      }
      try replace(saved, previous: current)
    }
    try uninstallLogin()
  }

  func status() throws {
    let current = try registry.arrowShape()
    let isSaved = (try? current.matches(original())) ?? false
    print("Same arrow in both slots:", try registry.samePair(as: current))
    print(
      "Arrow:", current.description, "style:", style(of: current)?.rawValue ?? "system",
      "original:", isSaved)
    print(
      "Preference:", try savedStyle().rawValue, "login item:", fs.fileExists(atPath: agent.path))
    if style(of: current) != nil {
      for data in current.pngs {
        guard let rep = NSBitmapImageRep(data: data) else { continue }
        let scale = CGFloat(rep.pixelsWide) / current.width
        let opacity =
          rep.colorAt(x: Int(current.x * scale), y: Int(current.y * scale))?.alphaComponent ?? 0
        print(rep.pixelsWide, "pixel click opacity", opacity)
      }
    }
  }

  @MainActor func settings() throws {
    NSApp.setActivationPolicy(.accessory)
    let dialog = NSAlert()
    dialog.messageText = "A-Worthy Pointer"
    let active = style(of: try registry.arrowShape())
    let scheduled = fs.fileExists(atPath: agent.path)
    let prompt =
      active.map { "\($0.title) is active. \($0.click)" } ?? "Choose your standard pointer."
    dialog.informativeText =
      prompt
      + "\n\nYour selection applies at login. Restore the original arrow to switch off automatic startup."
    if let png = shape(active ?? .logo).pngs.last { dialog.icon = NSImage(data: png) }
    var options: [Style] = [.logo, .gold]
    if let active, scheduled, try savedStyle() == active { options.removeAll { $0 == active } }
    let done = dialog.addButton(withTitle: "Done")
    done.keyEquivalent = "\r"
    for option in options { dialog.addButton(withTitle: "Use " + option.title) }
    if active != nil || scheduled { dialog.addButton(withTitle: "Restore Original Arrow") }
    NSApp.activate()
    let action =
      dialog.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    guard action > 0 else { return }
    if action <= options.count {
      try apply(options[action - 1])
    } else if action == options.count + 1 && (active != nil || scheduled) {
      try restore()
    }
  }
}

@main struct PointerMain {
  @MainActor static func main() {
    _ = NSApplication.shared
    let op = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("--") })
    do {
      let control = try PointerControl()
      switch op {
      case "--apply", "--logo": try control.apply(.logo)
      case "--gold": try control.apply(.gold)
      case "--restore": try control.restore()
      case "--status": break
      case "--login":
        for attempt in 0...3 {
          do {
            try control.apply()
            return
          } catch {
            guard attempt < 3 else { throw error }
            Thread.sleep(forTimeInterval: 1.0)
          }
        }
      case nil:
        try control.settings()
        return
      default: throw Problem("Unrecognised command.")
      }
      try control.status()
    } catch {
      if op == nil {
        NSAlert(error: error).runModal()
      } else {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
      }
      exit(1)
    }
  }
}
