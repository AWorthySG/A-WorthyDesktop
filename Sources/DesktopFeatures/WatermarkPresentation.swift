import AppKit

/// Draws the theme logo faintly across the middle of every display, above the wallpaper and below
/// desktop icons. The windows ignore the mouse, so clicks still reach the desktop.
@MainActor
final class WatermarkPresentation: NSObject {
    /// The logo's width as a share of the display's width.
    nonisolated static let widthShare: CGFloat = 0.46
    static let lightOpacity: CGFloat = 0.20
    static let darkOpacity: CGFloat = 0.14

    private var panels: [NSPanel] = []
    private var image: NSImage?
    private var dark = false
    private var observing = false

    var isVisible: Bool { !panels.isEmpty }

    func show(image: NSImage, dark: Bool) {
        let changed = image !== self.image || dark != self.dark || panels.isEmpty
        self.image = image
        self.dark = dark
        if !observing {
            NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification,
                                                   object: nil)
            observing = true
        }
        if changed { rebuild() }
    }

    func hide() {
        if observing {
            NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification,
                                                      object: nil)
            observing = false
        }
        panels.forEach { $0.close() }
        panels = []
        image = nil
    }

    /// The logo's frame, centred on a display of the given size.
    nonisolated static func logoFrame(for imageSize: NSSize, in bounds: NSRect) -> NSRect {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        var width = bounds.width * widthShare
        var height = width * imageSize.height / imageSize.width
        let maximumHeight = bounds.height * 0.4
        if height > maximumHeight {
            height = maximumHeight
            width = height * imageSize.width / imageSize.height
        }
        return NSRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
            .integral
    }

    @objc private func screensChanged() {
        guard image != nil else { return }
        rebuild()
    }

    private func rebuild() {
        panels.forEach { $0.close() }
        panels = []
        guard let image else { return }
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.ignoresMouseEvents = true
            panel.isMovable = false
            panel.isReleasedWhenClosed = false
            panel.isExcludedFromWindowsMenu = true
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            // Just above the wallpaper, below the desktop icons.
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            panel.setFrame(screen.frame, display: false)

            let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let view = NSImageView(frame: Self.logoFrame(for: image.size, in: container.bounds))
            view.imageScaling = .scaleProportionallyUpOrDown
            if dark {
                // The navy caption disappears on dark desktops, so draw the logo in white there.
                let template = image.copy() as? NSImage ?? image
                template.isTemplate = true
                view.image = template
                view.contentTintColor = .white
                view.alphaValue = Self.darkOpacity
            } else {
                view.image = image
                view.alphaValue = Self.lightOpacity
            }
            view.setAccessibilityElement(false)
            container.addSubview(view)
            panel.contentView = container
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }
}
