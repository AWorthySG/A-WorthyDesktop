import Foundation
import DesktopCore
import Testing
@testable import DesktopIntegrations

@MainActor
struct IntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AWORTHY_TEST_FOLDER_ICON_ROUNDTRIP"] == "1"))
    func folderIconRoundTripOnDisposableCheckoutFolder() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
        let scratch = checkout.appendingPathComponent(".build", isDirectory: true)
        let values = try scratch.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        try #require(values.isDirectory == true && values.isSymbolicLink == false)
        let uuid = UUID()
        let fixture = scratch.appendingPathComponent("icon-round-trip-\(uuid)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }

        let folder = fixture.appendingPathComponent("Disposable", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let marker = folder.appendingPathComponent("marker.txt")
        let markerContents = Data(uuid.uuidString.utf8)
        try markerContents.write(to: marker)
        let adapter = FolderIconAdapter(allowedRoot: fixture)
        let change = try adapter.makeChange(folder: folder, imageAt: makePNG(in: fixture))
        let transaction = try DesktopTransactionStore(
            directory: fixture.appendingPathComponent("Recovery"), adapters: [FolderIconAdapter.kind: adapter]
        )
        try #require(try adapter.capture(change.target) == nil)
        let applyIssues = try transaction.apply([change])
        try #require(applyIssues.isEmpty, "\(applyIssues.map(\.message))")
        let applied = try #require(try adapter.capture(change.target))
        #expect(adapter.matches(applied, expected: change.desired, for: change.target))
        #expect(transaction.outstandingTargets == [change.target])

        let restoreIssues = try transaction.restoreOriginals()
        try #require(restoreIssues.isEmpty, "\(restoreIssues.map(\.message))")
        #expect(try adapter.capture(change.target) == nil)
        #expect(transaction.outstandingTargets.isEmpty)
        #expect(transaction.pendingRecoveryTargets.isEmpty)
        #expect(try Data(contentsOf: marker) == markerContents)
    }

    @Test func folderPlanChecksIdentityAndLeavesDefaultIconUnchanged() throws {
        try withFixture { root in
            let folder = root.appendingPathComponent("Folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let image = try makePNG(in: root)
            let adapter = FolderIconAdapter(allowedRoot: root)

            let first = try adapter.makeChange(folder: folder, imageAt: image)
            let repeatPlan = try adapter.makeChange(folder: folder, imageAt: image)
            #expect(first.target == repeatPlan.target)
            #expect(first.desired != nil)
            #expect(try adapter.capture(first.target) == nil)
            try adapter.validate(first.desired, for: first.target)
            try adapter.validate(nil, for: first.target)
            #expect(adapter.matches(first.desired, expected: repeatPlan.desired, for: first.target))

            let existingIconFile = folder.appendingPathComponent("Icon\r")
            try Data("Existing file".utf8).write(to: existingIconFile)
            #expect(throws: IntegrationFailure.self) {
                _ = try adapter.capture(first.target)
            }
            try FileManager.default.removeItem(at: existingIconFile)

            try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("Moved"))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            #expect(throws: IntegrationFailure.self) {
                _ = try adapter.capture(first.target)
            }
        }
    }

    @Test func folderPlanRejectsAliasAndHiddenPaths() throws {
        try withFixture { root in
            let folder = root.appendingPathComponent(".hidden", isDirectory: true)
            let alias = root.appendingPathComponent("Alias")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
            let adapter = FolderIconAdapter(allowedRoot: root)
            let image = try makePNG(in: root)

            #expect(throws: IntegrationFailure.self) {
                _ = try adapter.makeChange(folder: folder, imageAt: image)
            }
            #expect(throws: IntegrationFailure.self) {
                _ = try adapter.makeChange(folder: alias, imageAt: image)
            }
        }
    }

    @Test func guidedDockBaselineSurvivesRestartAndChecksExactRestore() throws {
        try withFixture { root in
            let store = GuidedSettingsStore(directory: root)
            try store.saveBaseline(for: .dockPosition, observed: "Right")
            #expect(try store.records().first?.original == "Right")
            #expect(throws: IntegrationFailure.self) {
                try store.saveBaseline(for: .dockPosition, observed: "Left")
            }

            let restarted = GuidedSettingsStore(directory: root)
            #expect(throws: IntegrationFailure.self) {
                try restarted.verifyApplied(for: .dockPosition, observed: "Left")
            }
            try restarted.verifyApplied(for: .dockPosition, observed: "Bottom")
            #expect(try restarted.records().first?.stage == .applied)
            #expect(throws: IntegrationFailure.self) {
                try restarted.verifyRestored(for: .dockPosition, observed: "Bottom")
            }
            try restarted.verifyRestored(for: .dockPosition, observed: "Right")
            #expect(try restarted.records().first?.stage == .restored)
            try restarted.saveBaseline(for: .dockPosition, observed: "Left")
            #expect(try restarted.records().first?.original == "Left")
        }
    }

    @Test func guidedMenuBarBaselineCanRestoreBeforeApplyConfirmation() throws {
        try withFixture { root in
            let store = GuidedSettingsStore(directory: root)
            #expect(throws: IntegrationFailure.self) {
                try store.saveBaseline(for: .menuBarAutoHide, observed: "On")
            }
            try store.saveBaseline(for: .menuBarAutoHide, observed: "Never", desired: "On Desktop Only")
            #expect(try store.records().first?.stage == .baselineSaved)
            #expect(try store.records().first?.proposed == "On Desktop Only")
            try store.verifyRestored(for: .menuBarAutoHide, observed: "Never")
            #expect(try store.records().first?.stage == .restored)
        }
    }

    @Test func wallpaperHEICMetadataRejectsTimelinesAndAllowsPhotoMetadata() {
        #expect(!StaticImage.containsDynamicHEICMetadata([
            "{Exif}": ["DateTimeOriginal": "2024:10:17 12:34:56"],
            "{HEIF}": ["CanAnimate": false, "PrimaryImage": true],
        ]))
        #expect(StaticImage.containsDynamicHEICMetadata(["{HEIF}": ["CanAnimate": true]]))
        #expect(StaticImage.containsDynamicHEICMetadata(["apple_desktop:solar": "timeline"]))
        #expect(StaticImage.containsDynamicHEICMetadata(["metadata": [["h24": "time of day"]]]))
        #expect(StaticImage.containsDynamicHEICMetadata(["apple_desktop:apr": "appearance"]))
    }

    private func withFixture(_ run: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try run(root.resolvingSymlinksInPath())
    }

    private func makePNG(in root: URL) throws -> URL {
        // The generated diamond has translucent edges to exercise Finder's icon representations.
        let png = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAU0lEQVR4nK3SQQ0AIAwEwdpABwZrA7VgoL0tyT14wU4INM5eIVbCflCchExiiVB8CaH4EjKJJTKNW+QnLhHLDSxvYPkFyxxYJrFC2nMKCIonAK4HQAcx59XyY9UAAAAASUVORK5CYII="
        let data = try #require(Data(base64Encoded: png))
        let url = root.appendingPathComponent("Icon.png")
        try data.write(to: url)
        return url
    }
}
