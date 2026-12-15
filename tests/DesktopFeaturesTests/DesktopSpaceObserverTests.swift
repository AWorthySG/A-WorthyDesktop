import CoreGraphics
import Testing
@testable import DesktopFeatures

private func savedSpaceConfiguration() -> [String: Any] {
    // The first desktop can have a blank UUID, and IDs need not be consecutive.
    // 70 represents a background window unique to an otherwise empty desktop.
    let spaces: [[String: Any]] = [
        ["type": 0, "uuid": "", "id64": 1],
        ["type": 0, "uuid": "dev", "id64": 5],
        ["type": 4, "uuid": "full", "id64": 92, "fs_wid": 99],
        ["type": 0, "uuid": "admin", "id64": 4],
    ]
    let monitor: [String: Any] = ["Display Identifier": "Main", "Current Space": spaces[0], "Spaces": spaces]
    let windows: [[String: Any]] = [
        ["name": "", "windows": [8, 12, 42]],
        ["name": "dev", "windows": [8, 21, 42]],
        ["name": "admin", "windows": [8, 70]],
        ["name": "full", "windows": [8, 99]],
    ]
    return ["Management Data": ["Monitors": [monitor]], "Space Properties": windows]
}

@Test func spaceNumberUsesVisibleIDsInsteadOfStaleCurrentSpaceAndSkipsFullScreen() {
    let config = savedSpaceConfiguration()
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [8, 12, 42]) == 1)
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [8, 21, 42]) == 2)
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [8, 70]) == 3)
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [8, 99]) == nil)
}

@Test func sharedUnknownOrTransitioningWindowsDoNotPickADesktop() {
    let config = savedSpaceConfiguration()
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [8, 42, 400]) == nil)
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [12, 21]) == nil)
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: [70, 99]) == nil)
    #expect(DesktopSpaceObserver.number(in: config, visibleIDs: []) == nil)
    #expect(DesktopSpaceObserver.number(in: [:], visibleIDs: [12]) == nil)
}

@Test func panelsMustCoverAllOrdinaryDesktopsEvenWhenAlreadyOnDesktopOne() {
    var configuration = savedSpaceConfiguration()
    var properties = configuration["Space Properties"] as! [[String: Any]]
    properties[0]["windows"] = [8, 12, 42, 100, 101]
    properties[1]["windows"] = [8, 21, 42, 101]
    properties[2]["windows"] = [8, 70, 101]
    properties.append(["name": "other-display", "windows": [103]])
    configuration["Space Properties"] = properties

    #expect(DesktopSpaceObserver.hasPartialMembership(100, in: configuration)) // Only desktop 1
    #expect(DesktopSpaceObserver.hasPartialMembership(42, in: configuration)) // Missing desktop 3
    #expect(!DesktopSpaceObserver.hasPartialMembership(101, in: configuration)) // All except full screen
    #expect(!DesktopSpaceObserver.hasPartialMembership(99, in: configuration)) // Full screen only
    #expect(!DesktopSpaceObserver.hasPartialMembership(103, in: configuration))
    #expect(!DesktopSpaceObserver.hasPartialMembership(9999, in: configuration)) // Not recorded yet
    properties.remove(at: 2)
    configuration["Space Properties"] = properties
    #expect(!DesktopSpaceObserver.hasPartialMembership(100, in: configuration))
    #expect(!DesktopSpaceObserver.hasPartialMembership(100, in: [:]))
}

@Test func fullScreenUsesVisibleWindowNumbersEvenWhenTheSavedSpaceIsStale() {
    typealias Record = [String: Any]
    let ordinary: Record = ["type": 0, "uuid": "dev"]
    let first: Record = ["type": 4, "uuid": "first", "fs_wid": 5304]
    let second: Record = ["type": 4, "uuid": "second", "fs_wid": 4649]
    let other: Record = ["Display Identifier": "Other", "Spaces": [["type": 4, "fs_wid": 17]]]
    func match(_ current: Record, _ ids: [Int]) -> Bool {
        let main: Record = ["Display Identifier": "Main", "Current Space": current,
                            "Spaces": [ordinary, first, second]]
        let configuration: Record = ["Management Data": ["Monitors": [other, main]]]
        return DesktopSpaceObserver.hasVisibleFullScreen(in: configuration) {
            ids.map { [kCGWindowNumber as String: $0, kCGWindowLayer as String: 3] }
        }
    }
    #expect(match(ordinary, [8, 5304]))
    #expect(match(first, [4649]))
    #expect(!match(first, [8, 17]))
    #expect(!match(second, []))
}

@Test func ordinaryMaximisedWindowsAndUnknownSpacesSkipTheWindowQuery() {
    let spaces: [[String: Any]] = [
        ["type": 0, "fs_wid": 123], ["type": 4, "fs_wid": 0], ["type": 4], ["type": 7, "fs_wid": 123]
    ]
    let main: [String: Any] = ["Display Identifier": "Main", "Spaces": spaces]
    let configuration: [String: Any] = ["Management Data": ["Monitors": [main]]]
    for config in [configuration, [:]] {
        let visible = DesktopSpaceObserver.hasVisibleFullScreen(in: config) {
            Issue.record("No valid full-screen candidate should require a window query")
            return [[kCGWindowNumber as String: 123]]
        }
        #expect(!visible)
    }
}

@Test func restoredWindowWithAStaleFullScreenIDDoesNotHideTheDesktop() {
    let config = savedSpaceConfiguration()
    let desktop = Int(CGWindowLevelForKey(.desktopWindow))
    func matches(_ wallpaper: Int) -> Bool {
        DesktopSpaceObserver.hasVisibleFullScreen(in: config) {
            [[kCGWindowNumber as String: 99, kCGWindowLayer as String: 0],
             [kCGWindowNumber as String: 21, kCGWindowLayer as String: 0],
             [kCGWindowNumber as String: wallpaper, kCGWindowLayer as String: desktop - 1]]
        }
    }
    #expect(!matches(70))
    #expect(!matches(12))
    #expect(matches(8))
    #expect(matches(987))
}
