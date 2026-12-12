import Testing
@testable import DesktopFeatures

private func savedSpaceConfiguration() -> [String: Any] {
    // The first desktop can have a blank UUID, and IDs need not be consecutive.
    // 70 represents a background window unique to an otherwise empty desktop.
    let spaces: [[String: Any]] = [
        ["type": 0, "uuid": "", "id64": 1],
        ["type": 0, "uuid": "dev", "id64": 5],
        ["type": 4, "uuid": "full", "id64": 92],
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
