import DesktopCore
import Foundation
import Testing

private func chosen(_ pictures: [Int: String], enabled: Bool = true) -> DesktopWallpapers {
    var wallpapers = DesktopWallpapers()
    wallpapers.enabled = enabled
    for (desktop, picture) in pictures { wallpapers.setPicture(picture, for: desktop) }
    return wallpapers
}

/// Follows the order the switcher uses: record first, then change the picture.
private func visit(_ wallpapers: inout DesktopWallpapers, desktop: Int, showing: String) -> String {
    let step = wallpapers.step(desktop: desktop, showing: showing)
    let backup = wallpapers.needsBackup(desktop: desktop, showing: showing)
        ? DesktopWallpapers.Original(path: showing) : nil
    wallpapers.record(step, desktop: desktop, showing: showing, backup: backup)
    switch step {
    case .leave: return showing
    case let .show(picture): return picture
    case let .putBack(original): return original.path
    }
}

@Test func onlyTheThreeWorkspaceDesktopsWithAChosenPictureChange() {
    let wallpapers = chosen([1: "/teach.png", 3: "/admin.png"])
    #expect(wallpapers.step(desktop: 1, showing: "/old.png") == .show("/teach.png"))
    #expect(wallpapers.step(desktop: 2, showing: "/old.png") == .leave)
    #expect(wallpapers.step(desktop: 3, showing: "/admin.png") == .leave)
    for desktop in [nil, 0, 4, 56] as [Int?] {
        #expect(wallpapers.step(desktop: desktop, showing: "/old.png") == .leave)
    }
    #expect(chosen([1: "/teach.png"], enabled: false).step(desktop: 1, showing: "/old.png") == .leave)
}

@Test func eachDesktopKeepsItsEarlierPictureAndGetsItBackAfterTurningOff() {
    var wallpapers = chosen([1: "/teach.png", 2: "/dev.png"])
    #expect(visit(&wallpapers, desktop: 1, showing: "/one.png") == "/teach.png")
    #expect(visit(&wallpapers, desktop: 2, showing: "/two.png") == "/dev.png")
    #expect(visit(&wallpapers, desktop: 1, showing: "/teach.png") == "/teach.png")
    #expect(wallpapers.hasChanges)
    #expect(wallpapers.awaitingReturn.isEmpty)

    wallpapers.enabled = false
    #expect(wallpapers.awaitingReturn == [1, 2])
    #expect(visit(&wallpapers, desktop: 2, showing: "/dev.png") == "/two.png")
    #expect(wallpapers.awaitingReturn == [1])
    #expect(visit(&wallpapers, desktop: 1, showing: "/teach.png") == "/one.png")
    #expect(!wallpapers.hasChanges)
    #expect(visit(&wallpapers, desktop: 1, showing: "/one.png") == "/one.png")
}

@Test func changingTheChosenPictureKeepsTheFirstOriginal() {
    var wallpapers = chosen([1: "/teach.png"])
    #expect(visit(&wallpapers, desktop: 1, showing: "/one.png") == "/teach.png")
    wallpapers.setPicture("/teach-2.png", for: 1)
    #expect(visit(&wallpapers, desktop: 1, showing: "/teach.png") == "/teach-2.png")
    wallpapers.enabled = false
    #expect(wallpapers.step(desktop: 1, showing: "/teach-2.png") == .putBack(.init(path: "/one.png")))
}

@Test func aPictureSetByHandBecomesTheOneToPutBack() {
    var wallpapers = chosen([1: "/teach.png"])
    #expect(visit(&wallpapers, desktop: 1, showing: "/one.png") == "/teach.png")
    // The user picks another picture in System Settings while the feature is on.
    #expect(visit(&wallpapers, desktop: 1, showing: "/by-hand.png") == "/teach.png")
    wallpapers.enabled = false
    #expect(wallpapers.step(desktop: 1, showing: "/teach.png") == .putBack(.init(path: "/by-hand.png")))
}

@Test func aPictureSetByHandAfterTurningOffIsLeftAlone() {
    var wallpapers = chosen([1: "/teach.png"])
    #expect(visit(&wallpapers, desktop: 1, showing: "/one.png") == "/teach.png")
    wallpapers.enabled = false
    #expect(visit(&wallpapers, desktop: 1, showing: "/by-hand.png") == "/by-hand.png")
    #expect(!wallpapers.hasChanges)
    #expect(wallpapers.awaitingReturn.isEmpty)
}

@Test func removingADesktopsPictureReturnsOnlyThatDesktop() {
    var wallpapers = chosen([1: "/teach.png", 2: "/dev.png"])
    #expect(visit(&wallpapers, desktop: 1, showing: "/one.png") == "/teach.png")
    #expect(visit(&wallpapers, desktop: 2, showing: "/two.png") == "/dev.png")
    wallpapers.setPicture(nil, for: 2)
    #expect(wallpapers.awaitingReturn == [2])
    #expect(visit(&wallpapers, desktop: 2, showing: "/dev.png") == "/two.png")
    #expect(visit(&wallpapers, desktop: 1, showing: "/teach.png") == "/teach.png")
    #expect(wallpapers.awaitingReturn.isEmpty && wallpapers.hasChanges)
}

@Test func anInterruptedChangeIsRetriedWithoutLosingTheOriginal() {
    var wallpapers = chosen([1: "/teach.png"])
    // Recorded, then the app quit before macOS changed the picture.
    _ = visit(&wallpapers, desktop: 1, showing: "/one.png")
    #expect(wallpapers.step(desktop: 1, showing: "/one.png") == .show("/teach.png"))
    _ = visit(&wallpapers, desktop: 1, showing: "/one.png")
    wallpapers.enabled = false
    #expect(wallpapers.step(desktop: 1, showing: "/teach.png") == .putBack(.init(path: "/one.png")))
}

@Test func savedDesktopPicturesSurviveARoundTripAndRejectTheWrongShape() throws {
    var wallpapers = chosen([2: "/dev.png"])
    wallpapers.record(.show("/dev.png"), desktop: 2, showing: "/two.png",
                      backup: .init(path: "/two.png", copy: "/kept/two.png", options: Data("{}".utf8)))
    let data = try JSONEncoder().encode(wallpapers)
    #expect(try JSONDecoder().decode(DesktopWallpapers.self, from: data) == wallpapers)
    let short = Data(#"{"enabled":true,"desktops":[{}]}"#.utf8)
    #expect(throws: DecodingError.self) { _ = try JSONDecoder().decode(DesktopWallpapers.self, from: short) }
}
