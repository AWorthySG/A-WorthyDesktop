import AppKit

struct CursorShape: Codable {
  let width: CGFloat, height: CGFloat
  let x: CGFloat, y: CGFloat
  let frames: Int
  let interval: Double
  let pngs: [Data]
  var size: CGSize { CGSize(width: width, height: height) }
  var tip: CGPoint { CGPoint(x: x, y: y) }
  var description: String {
    "\(size) click \(tip), \(frames) frame(s), images \(pngs.compactMap {NSBitmapImageRep(data:$0)?.pixelsWide})"
  }
}
struct Problem: LocalizedError {
  let reason: String
  init(_ reason: String) { self.reason = reason }
  var errorDescription: String? { reason }
}
func symbol<F>(_ name: String, _: F.Type) throws -> F {
  guard let addr = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
    throw Problem("This version of macOS does not expose \(name).")
  }
  return unsafeBitCast(addr, to: F.self)
}

struct Registry {
  typealias Connection = @convention(c) () -> UInt32
  typealias Lookup =
    @convention(c) (
      UInt32, UnsafePointer<CChar>, UnsafeMutablePointer<CGSize>, UnsafeMutablePointer<CGPoint>,
      UnsafeMutablePointer<Int>, UnsafeMutablePointer<Double>, UnsafeMutablePointer<CFArray?>
    ) -> Int32
  typealias RoleName = @convention(c) (Int32) -> UnsafePointer<CChar>?
  let connection: UInt32
  let lookup: Lookup
  let roleName: RoleName
  init() throws {
    connection = try symbol("CGSMainConnectionID", Connection.self)()
    lookup = try symbol("CGSCopyRegisteredCursorImages", Lookup.self)
    roleName = try symbol("CGSCursorNameForSystemCursor", RoleName.self)
  }
  func snapshot(_ key: String) throws -> CursorShape {
    var size = CGSize.zero
    var tip = CGPoint.zero
    var count = 0
    var duration = 0.0
    var objects: CFArray?
    let code = key.withCString { lookup(connection, $0, &size, &tip, &count, &duration, &objects) }
    guard code == 0, let objects else { throw Problem("Cannot read \(key): \(code)") }
    let data = try (objects as NSArray).map { item -> Data in
      if let data = item as? Data { return data }
      guard CFGetTypeID(item as CFTypeRef) == CGImage.typeID,
        let png = NSBitmapImageRep(cgImage: item as! CGImage).representation(
          using: .png, properties: [:])
      else { throw Problem("Unreadable bitmap for \(key)") }
      return png
    }
    guard size.width > 0, size.height > 0, !data.isEmpty else {
      throw Problem("Missing artwork for \(key)")
    }
    return CursorShape(
      width: size.width, height: size.height, x: tip.x, y: tip.y, frames: count, interval: duration,
      pngs: data)
  }
}
