import AppKit

/// An opt-in guide for a framed photo on a static wallpaper. All measurements
/// here use the original wallpaper's pixels, starting at its top-left corner.
struct LauncherPhotoGuide: Decodable {
    let wallpaper: URL
    let bytes: Int
    let modified: Date
    let pixels: CGSize
    let photo: CGRect

    /// The viewport includes the space just vacated by the photo. Keep it on
    /// the same horizontal centre and align the photo to physical pixels.
    func viewport(display: CGRect, launcher: CGRect, scale: CGFloat) -> CGRect? {
        guard scale > 0, pixels.width > 0, pixels.height > 0,
              display.size.width * scale == pixels.width, display.size.height * scale == pixels.height,
              !photo.isEmpty, photo.minX >= 6, CGRect(origin: .zero, size: pixels).contains(photo),
              display.intersects(launcher) else { return nil }
        let top = display.maxY - photo.minY / scale
        let photoTop = ((launcher.minY - 12) * scale).rounded(.down) / scale
        let bottom = photoTop - photo.height / scale
        guard photoTop < top, bottom >= display.minY else { return nil }
        return CGRect(x: display.minX + photo.minX / scale, y: bottom,
                      width: photo.width / scale, height: top - bottom)
    }

    func matches(_ url: URL) -> Bool {
        guard url.isFileURL, url.standardizedFileURL == wallpaper.standardizedFileURL,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let date = info.contentModificationDate else { return false }
        return info.fileSize == bytes && abs(date.timeIntervalSince(modified)) < 0.001
    }
}

/// The wallpaper stays untouched. Show the same photo in a click-through
/// desktop view below Finder icons only while its matching launcher is visible.
@MainActor
final class LauncherPhoto: NSObject {
    private var panel: NSPanel?
    private weak var launcher: NSPanel?
    private let guide: LauncherPhotoGuide

    init?(directory: URL?) {
        guard let url = directory?.appending(path: "launcher-photo.json"),
              let data = try? Data(contentsOf: url),
              let guide = try? JSONDecoder().decode(LauncherPhotoGuide.self, from: data) else { return nil }
        self.guide = guide
        super.init()
        // Recheck when returning from Wallpaper settings, including changes
        // made without switching Spaces. No display timer or pointer tracking.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    func update(_ launcher: NSPanel?) {
        self.launcher = launcher
        refresh()
    }

    @objc private func refresh() {
        guard let launcher, launcher.isVisible, let screen = launcher.screen,
              let frame = guide.viewport(display: screen.frame, launcher: launcher.frame, scale: screen.backingScaleFactor),
              let url = NSWorkspace.shared.desktopImageURL(for: screen), guide.matches(url) else {
            panel?.close()
            panel = nil
            return
        }

        if panel == nil {
            guard let wallpaper = NSImage(contentsOf: url), wallpaper.size == guide.pixels else { return }
            let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            window.isExcludedFromWindowsMenu = true
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.canHide = false
            window.hasShadow = false
            window.isMovable = false
            window.animationBehavior = .none
            window.ignoresMouseEvents = true
            window.contentView = PhotoColumn(wallpaper: wallpaper, photo: guide.photo)
            panel = window
        }
        guard let panel else { return }
        panel.contentView?.needsDisplay = true
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        DesktopPanelVisibility.showOnDesktop(panel)
    }
}

@MainActor
final class PhotoColumn: NSView {
    private let wallpaper: NSImage
    private let source: CGRect

    init(wallpaper: NSImage, photo: CGRect) {
        self.wallpaper = wallpaper
        source = CGRect(x: photo.minX, y: wallpaper.size.height - photo.maxY, width: photo.width, height: photo.height)
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        if DesktopPrivacy.active {
            let gradient = NSGradient(starting: NSColor(srgbRed: 1, green: 0.9, blue: 0.86, alpha: 1),
                                      ending: NSColor(srgbRed: 0.84, green: 0.93, blue: 1, alpha: 1))
            gradient?.draw(in: bounds, angle: -90)
            let text = NSAttributedString(string: "A-Worthy Education", attributes: [
                .foregroundColor: NSColor(srgbRed: 0.14, green: 0.19, blue: 0.3, alpha: 1),
                .font: NSFont(name: "Nunito-ExtraBold", size: 25) ?? .boldSystemFont(ofSize: 25)])
            text.draw(at: NSPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY))
            return
        }
        let scale = bounds.width / source.width
        guard scale > 0 else { return }
        let height = source.height * scale
        let gap = bounds.height - height
        // Continue the wallpaper's vertical gradient from the clear margin
        // beside the frame. The original picture is displayed at native size.
        if gap > 0 {
            let margin = CGRect(x: source.minX - 5, y: source.maxY - gap / scale, width: 2, height: gap / scale)
            wallpaper.draw(in: CGRect(x: 0, y: height, width: bounds.width, height: gap),
                           from: margin, operation: .copy, fraction: 1)
        }
        wallpaper.draw(in: CGRect(x: 0, y: 0, width: bounds.width, height: height),
                       from: source, operation: .copy, fraction: 1)
    }
}
