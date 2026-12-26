import AppKit
import Testing
@testable import DesktopFeatures

@Test func bothPanelsJoinEveryDesktopIndependentlyOfTheManager() {
    let behaviour = DesktopPanelVisibility.collectionBehavior
    #expect(behaviour.contains(.canJoinAllSpaces))
    #expect(behaviour.contains(.canJoinAllApplications))
    #expect(behaviour.contains(.stationary))
    #expect(behaviour.contains(.ignoresCycle))
    #expect(!behaviour.contains(.fullScreenNone))
    #expect(!behaviour.contains(.fullScreenAuxiliary))
    #expect(!behaviour.contains(.moveToActiveSpace))
}

@Test @MainActor func launchInFullScreenRegistersHiddenPanelsBeforeTheirFirstReveal() {
    _ = NSApplication.shared
    for level in [NSWindow.Level.floating.rawValue - 1, Int(CGWindowLevelForKey(.dockWindow)) + 1] {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 2, height: 2),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        defer { panel.orderOut(nil) }
        panel.level = NSWindow.Level(rawValue: level)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSView(frame: panel.frame)
        #expect(!panel.isVisible)
        DesktopPanelVisibility.suspendForFullScreen(panel)
        #expect(panel.isVisible)
        #expect(panel.collectionBehavior == DesktopPanelVisibility.collectionBehavior)
        #expect(panel.alphaValue == 0)
        #expect(panel.ignoresMouseEvents)
        #expect(!panel.isKeyWindow)
        let id = panel.windowNumber
        // The auto-hidden Dock stays below the display until its edge is hit.
        panel.setFrameOrigin(NSPoint(x: 0, y: -2))
        DesktopPanelVisibility.showOnDesktop(panel)
        #expect(panel.windowNumber == id)
        #expect(panel.isVisible)
        #expect(panel.alphaValue == 1)
        #expect(!panel.ignoresMouseEvents)
        #expect(!panel.isKeyWindow)
    }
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

@Test func missingFullScreenSpaceUsesFocusedWindowOnlyWhenAvailable() {
    #expect(DesktopPanelVisibility.action(systemFullScreen: false, canReadFocus: true, desktop: nil) == .checkFocus)
    for desktop in 1...3 {
        #expect(DesktopPanelVisibility.action(systemFullScreen: false, canReadFocus: true, desktop: desktop) == .show)
    }
}

@Test func systemFullScreenAndUnavailableFocusSkipDesktopLookup() {
    func unexpected() -> Int? {
        Issue.record("Should not inspect visible windows")
        return nil
    }
    #expect(DesktopPanelVisibility.action(systemFullScreen: true, canReadFocus: true, desktop: unexpected()) == .hide)
    #expect(DesktopPanelVisibility.action(systemFullScreen: false, canReadFocus: false, desktop: unexpected()) == .show)
}
