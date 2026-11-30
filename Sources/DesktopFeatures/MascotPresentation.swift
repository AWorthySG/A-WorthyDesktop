import AppKit
import ImageIO

@MainActor
final class MascotPresentation: NSObject {
    private static let frameWidth = 192
    private static let frameHeight = 208
    private static let displaySize = NSSize(width: 190, height: 209)
    private static let verticalInset: CGFloat = 12
    private static let burstCells = [(0, 0), (1, 0), (1, 1), (1, 2), (1, 3), (1, 4), (1, 5), (1, 6), (1, 7), (0, 0)]

    private let frames: [NSImage]
    private var panel: NSPanel?
    private var imageView: NSImageView?
    private var sticker: NSImage?
    private var animation: Task<Void, Never>?
    private var corner: MascotCorner = .bottomRight

    var legacyPreviewImage: NSImage? { frames.count == Self.burstCells.count ? frames.first : nil }
    private var restingImage: NSImage? { sticker ?? legacyPreviewImage }

    init(spriteURL: URL?) {
        if let spriteURL,
           let source = CGImageSourceCreateWithURL(spriteURL as CFURL, nil),
           let atlas = CGImageSourceCreateImageAtIndex(source, 0, nil),
           atlas.width == 1536, atlas.height == 2288 {
            frames = Self.burstCells.compactMap { row, column in
                let rectangle = CGRect(
                    x: column * Self.frameWidth, y: row * Self.frameHeight,
                    width: Self.frameWidth, height: Self.frameHeight
                )
                guard let frame = atlas.cropping(to: rectangle) else { return nil }
                return NSImage(cgImage: frame, size: Self.displaySize)
            }
        } else {
            frames = []
        }
        super.init()
    }

    func show(corner: MascotCorner, sticker: NSImage?) {
        let changedSticker = self.sticker !== sticker
        self.sticker = sticker
        guard restingImage != nil else {
            hide()
            return
        }
        self.corner = corner
        if changedSticker { stopBurst() }
        if panel == nil {
            let window = NSPanel(
                contentRect: NSRect(origin: .zero, size: Self.displaySize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.ignoresMouseEvents = true
            window.isMovable = false
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            window.animationBehavior = .none
            window.isReleasedWhenClosed = false
            window.isExcludedFromWindowsMenu = true
            let container = NSView(frame: NSRect(origin: .zero, size: Self.displaySize))
            let imageView = NSImageView(frame: container.bounds.insetBy(dx: 0, dy: Self.verticalInset))
            imageView.image = restingImage
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.setAccessibilityElement(false)
            container.addSubview(imageView)
            window.contentView = container
            self.imageView = imageView
            panel = window
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(accessibilityChanged),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
            )
            NotificationCenter.default.addObserver(
                self, selector: #selector(screensChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil
            )
        }
        guard let panel else { return }
        let wasVisible = panel.isVisible
        placePanel()
        if !wasVisible { panel.orderFrontRegardless() }
        if !wasVisible || changedSticker { playBurst() }
    }

    func hide() {
        stopBurst()
        panel?.orderOut(nil)
    }

    func playBurst() {
        guard panel?.isVisible == true, restingImage != nil else { return }
        stopBurst()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        animation = Task { [weak self] in
            guard let self else { return }
            if sticker != nil {
                let frames = 14
                for frame in 1...frames {
                    do { try await Task.sleep(for: .milliseconds(24)) } catch { return }
                    let progress = Double(frame) / Double(frames)
                    moveSticker(by: CGFloat(sin(progress * .pi)) * 10)
                }
                moveSticker(by: 0)
            } else {
                for image in frames.dropFirst() {
                    do { try await Task.sleep(for: .milliseconds(105)) } catch { return }
                    imageView?.image = image
                }
            }
        }
    }

    func stopBurst() {
        animation?.cancel()
        animation = nil
        imageView?.image = restingImage
        moveSticker(by: 0)
    }

    private func moveSticker(by offset: CGFloat) {
        imageView?.setFrameOrigin(NSPoint(x: 0, y: Self.verticalInset + offset))
    }

    private func placePanel() {
        guard let panel else { return }
        let pointer = NSEvent.mouseLocation
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(pointer) }
        let screen = panel.isVisible ? (panel.screen ?? pointerScreen ?? NSScreen.main)
            : (pointerScreen ?? NSScreen.main)
        guard let available = screen?.visibleFrame else { return }
        let margin = CGFloat(20)
        let trailing = corner == .bottomRight || corner == .topRight
        let top = corner == .topRight || corner == .topLeft
        let x = trailing ? available.maxX - panel.frame.width - margin : available.minX + margin
        let y = top ? available.maxY - panel.frame.height - margin : available.minY + margin
        panel.setFrameOrigin(NSPoint(x: max(available.minX, x), y: max(available.minY, y)))
    }

    @objc private func accessibilityChanged() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopBurst()
        }
    }

    @objc private func screensChanged() {
        if panel?.isVisible == true {
            placePanel()
        }
    }
}
