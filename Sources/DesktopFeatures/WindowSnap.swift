import AppKit
import DesktopCore

enum WindowSnapZone: CaseIterable {
    case left, right, topLeft, bottomLeft, topRight, bottomRight, first, middle, last

    static func zone(at point: CGPoint, in area: WindowArea) -> Self? {
        let screen = area.display
        guard point.x >= screen.minX, point.x <= screen.maxX,
              point.y >= screen.minY, point.y <= screen.maxY else { return nil }
        let x = point.x - screen.minX, y = point.y - screen.minY
        let top = y >= screen.height - 68, bottom = y <= 68
        if (x <= 16 || x >= screen.width - 16) ||
            ((top || bottom) && (x <= 68 || x >= screen.width - 68)
                && (y < 16 || y > screen.height - 16)) {
            let left = x < screen.width / 2
            if bottom { return left ? .bottomLeft : .bottomRight }
            if top { return left ? .topLeft : .topRight }
            return left ? .left : .right
        }
        if y >= screen.height - 16 || abs(point.y - area.area.maxY) <= 9 {
            return x < screen.width / 3 ? .first : (x < screen.width * 2 / 3 ? .middle : .last)
        }
        return nil
    }

    func frame(in space: WindowArea) -> CGRect? {
        let a = space.area
        let result: CGRect
        switch self {
        case .left: result = space.halves[0]
        case .right: result = space.halves[1]
        case .topLeft, .bottomLeft, .topRight, .bottomRight:
            let half = space.halves[self == .topLeft || self == .bottomLeft ? 0 : 1]
            let height = floor((a.height - 8) / 2)
            let y = self == .topLeft || self == .topRight ? a.maxY - height : a.minY
            result = CGRect(x: half.minX, y: y, width: half.width, height: height)
        case .first, .middle, .last:
            let width = floor((a.width - 16) / 3)
            let x = a.minX + (self == .first ? 0 : self == .middle ? 1 : 2) * (width + 8)
            result = CGRect(x: x, y: a.minY, width: self == .last ? a.maxX - x : width, height: a.height)
        }
        return result.width >= 160 && result.height >= 90 ? result : nil
    }
}

struct WindowDrag {
    let initial: DesktopWindow
    let start: CGPoint
    let space: WindowArea

    /// Never mistake selecting text, dragging a file, or resizing for moving a title bar.
    func destination(_ current: DesktopWindow, point: CGPoint, space: WindowArea) -> CGRect? {
        guard current.id == initial.id, current.pid == initial.pid,
              self.space.desktop == space.desktop, self.space.display == space.display,
              self.space.area == space.area, current.frame.size == initial.frame.size,
              initial.frame.contains(start), start.y >= initial.frame.maxY - 64,
              abs(current.frame.minX - initial.frame.minX) + abs(current.frame.minY - initial.frame.minY) >= 12,
              abs((point.x - current.frame.minX) - (start.x - initial.frame.minX)) < 48,
              abs((point.y - current.frame.maxY) - (start.y - initial.frame.maxY)) < 100 else { return nil }
        return WindowSnapZone.zone(at: point, in: space)?.frame(in: space)
    }
}

/// Only Shift-dragged external windows qualify. The preview ignores clicks and
/// never takes focus. There is no poller or keyboard listener.
@MainActor
final class WindowSnapController {
    static let shared = WindowSnapController()
    static let key = "WorkspaceShiftSnap"
    private var monitor: Any?
    private var drag: WindowDrag?
    private var preview: NSPanel?
    private var lastProbe = 0.0
    private var timeout: Task<Void, Never>?
    private let manager = WindowProjectManager.shared

    func start() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        clear()
        guard UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    private func clear() {
        timeout?.cancel()
        timeout = nil
        drag = nil
        preview?.orderOut(nil)
    }

    private func handle(_ event: NSEvent) {
        let down = event.type == .leftMouseDown
        let end = event.type == .leftMouseUp
        if down { clear() }
        guard down || drag != nil else { return }
        guard event.modifierFlags.contains(.shift), !manager.busy, DockBadgeReader.isAllowed else {
            clear()
            return
        }
        if !down && !end && event.timestamp - lastProbe < 0.055 { return }
        lastProbe = event.timestamp
        let point = NSEvent.mouseLocation
        guard let space = manager.current(),
              let first = DesktopWindow.visible(mainTop: space.mainTop, display: space.display,
                  excluding: Set(manager.settings.excluded.keys), draggedID: drag?.initial.id).first,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == first.pid else { clear(); return }
        if down {
            guard first.frame.contains(point), point.y >= first.frame.maxY - 64 else { return }
            drag = WindowDrag(initial: first, start: point, space: space)
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.clear()
            }
            return
        }
        let target = drag?.destination(first, point: point, space: space)
        if end {
            let shown = preview?.isVisible == true && preview?.isOnActiveSpace == true && preview?.frame == target
            clear()
            if shown, let target, NSEvent.pressedMouseButtons == 0 {
                manager.snap(first, to: target, on: space)
            }
        } else if let target {
            if preview == nil {
                let panel = NSPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .canJoinAllApplications]
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.isOpaque = false
                panel.isExcludedFromWindowsMenu = true
                panel.backgroundColor = .clear
                panel.level = .floating
                panel.hasShadow = false
                panel.animationBehavior = .none
                let view = NSView()
                view.wantsLayer = true
                view.layer?.backgroundColor = NSColor.systemTeal.withAlphaComponent(0.17).cgColor
                view.layer?.borderColor = NSColor.systemTeal.cgColor
                view.layer?.borderWidth = 3
                view.layer?.cornerRadius = 16
                panel.contentView = view
                preview = panel
            }
            preview?.setFrame(target, display: true)
            preview?.orderFrontRegardless()
        } else { preview?.orderOut(nil) }
    }
}

@MainActor
public enum DesktopSnapping {
    public static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: WindowSnapController.key) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: WindowSnapController.key)
            WindowSnapController.shared.start()
        }
    }
    public static var hasAccess: Bool { DockBadgeReader.isAllowed }
}
