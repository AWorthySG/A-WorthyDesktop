import DesktopCore
import Testing

@Test func setupTurnsOnEverythingTickedThatIsOff() {
    let setup = DesktopSetup()
    #expect(setup.changes(from: .init(hasPicture: true)) == [.dock, .topBar, .lessons, .wallpapers])
    #expect(setup.changes(from: .init(on: [.dock, .lessons], hasPicture: true)) == [.topBar, .wallpapers])
    #expect(setup.changes(from: .init(on: Set(DesktopSetup.Feature.allCases))).isEmpty)
}

@Test func setupLeavesUntickedFeaturesAlone() {
    var setup = DesktopSetup()
    setup.selected = [.topBar]
    #expect(setup.changes(from: .init(hasPicture: true)) == [.topBar])
    // Unticking something that is already on never asks to turn it off.
    #expect(setup.changes(from: .init(on: [.dock, .topBar])).isEmpty)
}

@Test func picturesWaitForAChoiceAndForTheThemedWallpaperToGo() {
    let setup = DesktopSetup()
    let empty = DesktopSetup.State()
    #expect(DesktopSetup.blocker(for: .wallpapers, in: empty) == .noPictureChosen)
    #expect(setup.changes(from: empty) == [.dock, .topBar, .lessons])

    let themed = DesktopSetup.State(hasPicture: true, hasThemedWallpaper: true)
    #expect(DesktopSetup.blocker(for: .wallpapers, in: themed) == .themedWallpaperApplied)
    #expect(!setup.changes(from: themed).contains(.wallpapers))

    #expect(DesktopSetup.blocker(for: .wallpapers, in: .init(on: [.wallpapers])) == nil)
    #expect(DesktopSetup.blocker(for: .dock, in: themed) == nil)
}

@Test func versionNamesTheBuildAndCommit() throws {
    let packaged = try #require(AppVersion(info: [
        "CFBundleShortVersionString": "0.3.0", "CFBundleVersion": "14", AppVersion.commitKey: "73d5424"
    ]))
    #expect(packaged.label == "Version 0.3.0 (14)")
    #expect(packaged.detail == "Version 0.3.0 (14), commit 73d5424")

    let older = try #require(AppVersion(info: ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "13"]))
    #expect(older.detail == "Version 0.2.0 (13)")
    #expect(AppVersion(info: [:]) == nil)
}
