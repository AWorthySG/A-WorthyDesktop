import AppKit
import SwiftUI

/// The hot edge and delay apply only to the A-Worthy panel. No system Dock or
/// Accessibility preferences change when the user adjusts these.
enum DockEdgeDepth: String, CaseIterable {
    case precise = "Precise", normal = "Normal", easy = "Easy"

    var points: CGFloat {
        switch self { case .precise: 2; case .normal: 5; case .easy: 10 }
    }
}

enum DockHideDelay: String, CaseIterable {
    case quick = "Quick", normal = "Normal", relaxed = "Relaxed"

    var seconds: TimeInterval {
        switch self { case .quick: 0.16; case .normal: 0.4; case .relaxed: 0.8 }
    }
}

/// Passing through the edge shows the Dock immediately, including during file
/// drags. A brief excursion out of the panel should not close it mid-gesture.
struct DockEdgeTracker {
    private var leftAt: TimeInterval?

    mutating func shouldShow(revealed: Bool, point: CGPoint, screen: CGRect, panel: CGRect,
                             menuOpen: Bool, sensitivity: DockEdgeDepth, grace: DockHideDelay,
                             now: TimeInterval) -> Bool {
        let inEdge = point.y >= screen.minY && point.y <= screen.minY + sensitivity.points
            && point.x >= screen.minX && point.x < screen.maxX
        if !revealed {
            leftAt = nil
            return inEdge
        }
        if menuOpen || inEdge || panel.insetBy(dx: -12, dy: -24).contains(point) {
            leftAt = nil
            return true
        }
        if leftAt == nil { leftAt = now }
        return now - (leftAt ?? now) < grace.seconds
    }
}

/// Separate, pointer-transparent strip. Keep the real Dock fully parked so it
/// never steals clicks near the screen edge and remains observable as hidden.
@MainActor
final class DockHandle {
    private var window: NSPanel?

    func place(on screen: NSScreen, show: Bool) {
        guard show else { hide(); return }
        let frame = NSRect(x: screen.frame.midX - 52, y: screen.frame.minY + 1, width: 104, height: 6)
        let panel = window ?? create(frame)
        window = panel
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible || !panel.isOnActiveSpace { panel.orderFrontRegardless() }
    }

    func hide() {
        if let window, window.isVisible { window.orderOut(nil) }
    }

    private func create(_ frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = NSHostingView(rootView:
            Capsule()
                .fill(LinearGradient(colors: [StickerPalette.mint, StickerPalette.lens, StickerPalette.cream],
                                     startPoint: .leading, endPoint: .trailing))
                .overlay(Capsule().strokeBorder(StickerPalette.ink.opacity(0.52), lineWidth: 1))
                .frame(width: frame.width, height: frame.height)
                .accessibilityHidden(true))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = DesktopPanelVisibility.collectionBehavior
        return panel
    }
}

struct DockEdgeControls: View {
    @ObservedObject var settings: WorkspacePreferences

    var body: some View {
        Toggle("Show pastel handle when hidden", isOn: $settings.showsHandle)
        Picker("Reveal sensitivity", selection: $settings.sensitivity) {
            ForEach(DockEdgeDepth.allCases, id: \.self) { depth in
                Text("\(depth.rawValue) · \(Int(depth.points)) pt").tag(depth)
            }
        }
        Picker("Delay before hiding", selection: $settings.grace) {
            ForEach(DockHideDelay.allCases, id: \.self) { delay in
                Text("\(delay.rawValue) · \(Int(delay.seconds * 1000)) ms").tag(delay)
            }
        }
        Toggle("Show Shelf count on Shitbox", isOn: $settings.showsShelfCount)
    }
}
