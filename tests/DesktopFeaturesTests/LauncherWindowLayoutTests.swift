import CoreGraphics
import DesktopCore
import Testing
@testable import DesktopFeatures

private func macBookLayout(dockHeight: CGFloat = 0) -> LauncherWindowLayout {
    let barTop = 924 - TopBarLayout.menuBarGap
    return LauncherWindowLayout(
        display: CGRect(x: 0, y: 0, width: 1470, height: 956),
        visible: CGRect(x: 0, y: dockHeight, width: 1470, height: 924 - dockHeight),
        launcher: CGRect(x: 0, y: barTop - TopBarLayout.height, width: 1470, height: TopBarLayout.height)
    )
}

@Test func overlappingWindowKeepsItsWidthHeightAndHorizontalPosition() {
    let layout = macBookLayout(dockHeight: 80)
    let window = CGRect(x: 234, y: 300, width: 980, height: 620)
    let expected = CGRect(x: 234, y: 230, width: 980, height: 620)
    #expect(layout.frame(for: window, resizable: true) == expected)
    #expect(layout.frame(for: window, resizable: false) == expected)
    #expect(layout.frame(for: expected, resizable: true) == nil)
    #expect(layout.frame(for: window.offsetBy(dx: 0, dy: -180), resizable: true) == nil)
}

@Test func tallWindowsUseTheSpaceBetweenTheLauncherAndTheVisibleBottomEdge() {
    let window = CGRect(x: 0, y: 0, width: 1470, height: 924)
    #expect(macBookLayout().frame(for: window, resizable: true)
            == CGRect(x: 0, y: 0, width: 1470, height: 850))
    let dockVisible = macBookLayout(dockHeight: 80)
    #expect(dockVisible.frame(for: window, resizable: true)
            == CGRect(x: 0, y: 80, width: 1470, height: 770))
    #expect(dockVisible.frame(for: window, resizable: false) == nil)
}

@Test func launcherPlacementUsesGlobalCoordinatesOnAnOffsetDisplay() {
    let layout = LauncherWindowLayout(
        display: CGRect(x: -1920, y: -300, width: 1920, height: 1080),
        visible: CGRect(x: -1920, y: -250, width: 1920, height: 1000),
        launcher: CGRect(x: -1320, y: 680, width: 720, height: 60)
    )
    let window = CGRect(x: -1450, y: -225, width: 920, height: 960)
    #expect(layout.frame(for: window, resizable: true)
            == CGRect(x: -1450, y: -250, width: 920, height: 924))
    let besideLauncher = CGRect(x: -1900, y: 220, width: 480, height: 520)
    #expect(layout.frame(for: besideLauncher, resizable: true) == nil)
}

@Test func launcherRespectsALowerVisibleTopEdge() {
    let layout = LauncherWindowLayout(
        display: CGRect(x: 0, y: 0, width: 1470, height: 956),
        visible: CGRect(x: 0, y: 0, width: 1470, height: 830),
        launcher: macBookLayout().launcher
    )
    let window = CGRect(x: 200, y: 310, width: 900, height: 600)
    #expect(layout.frame(for: window, resizable: true)
            == CGRect(x: 200, y: 230, width: 900, height: 600))
}

@Test func launcherIgnoresOtherDisplaysAndInvalidWindows() {
    let layout = macBookLayout()
    for window in [
        CGRect(x: 1370, y: 200, width: 720, height: 710), // Mostly on the display to the right.
        CGRect(x: 400, y: 1000, width: 680, height: 540),
        CGRect(x: 400, y: 200, width: 0, height: 710),
        CGRect(x: 400, y: 900, width: 680, height: 0),
        CGRect.null,
    ] {
        #expect(layout.frame(for: window, resizable: true) == nil)
    }
}
