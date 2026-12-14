import AppKit
import Testing
@testable import DesktopFeatures

@Test func bothPanelsJoinEveryDesktopIndependentlyOfTheManager() {
    let behaviour = DesktopPanelVisibility.collectionBehavior
    #expect(behaviour.contains(.canJoinAllSpaces))
    #expect(behaviour.contains(.stationary))
    #expect(behaviour.contains(.ignoresCycle))
    #expect(!behaviour.contains(.fullScreenNone))
    #expect(!behaviour.contains(.fullScreenAuxiliary))
    #expect(!behaviour.contains(.moveToActiveSpace))
}

@Test @MainActor func fullScreenRetainsBothPanelRegistrationsWithoutTakingFocusOrClicks() {
    _ = NSApplication.shared
    let panel = NSPanel(contentRect: NSRect(x: 15, y: 15, width: 2, height: 2),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.contentView = NSView(frame: panel.frame)
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    defer { panel.orderOut(nil) }
    for level in [NSWindow.Level.floating.rawValue - 1, Int(CGWindowLevelForKey(.dockWindow)) + 1] {
        panel.level = NSWindow.Level(rawValue: level)
        panel.collectionBehavior = .moveToActiveSpace
        DesktopPanelVisibility.showOnDesktop(panel)
        let number = panel.windowNumber
        for _ in 0..<2 {
            DesktopPanelVisibility.suspendForFullScreen(panel)
            #expect(panel.isVisible) // Still ordered, but invisible and click-through.
            #expect(panel.contentView?.isHidden == true)
            #expect(panel.alphaValue == 0)
            #expect(panel.ignoresMouseEvents)
            DesktopPanelVisibility.showOnDesktop(panel)
            #expect(panel.windowNumber == number)
            #expect(panel.contentView?.isHidden == false)
            #expect(panel.alphaValue == 1)
            #expect(!panel.ignoresMouseEvents)
            #expect(panel.collectionBehavior == DesktopPanelVisibility.collectionBehavior)
            #expect(panel.isVisible)
            #expect(!panel.isKeyWindow)
        }
        panel.orderOut(nil)
    }
}

@Test func fullScreenAndPresentationModesHideBothPanels() {
    let modes: [NSApplication.PresentationOptions] = [
        .fullScreen, [.fullScreen, .autoHideMenuBar, .autoHideDock],
        [.hideDock, .hideMenuBar], [.fullScreen, .autoHideToolbar]
    ]
    for mode in modes {
        #expect(DesktopPanelVisibility.shouldHide(for: mode))
    }
}

@Test func normalWindowsAndAutoHidePreferencesKeepThePanelsAvailable() {
    let modes: [NSApplication.PresentationOptions] = [
        [], .autoHideDock, .autoHideMenuBar, [.autoHideDock, .autoHideMenuBar], .hideDock
    ]
    for mode in modes {
        #expect(!DesktopPanelVisibility.shouldHide(for: mode))
    }
}
