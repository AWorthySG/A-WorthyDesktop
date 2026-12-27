import Foundation
import Testing
import DesktopCore
@testable import DesktopFeatures

struct WorkspaceEssentialsTests {
    private func display(_ number: Int = 1) throws -> WindowArea {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        return try #require(WindowArea(desktop: number, mainTop: 956, display: screen,
            visible: screen.insetBy(dx: 0, dy: 24), launcher: CGRect(x: 0, y: 856, width: 1470, height: 66)))
    }

    @Test func scaleBounds() {
        #expect(DesktopReadability.bounded(0) == 100)
        #expect(DesktopReadability.bounded(110) == 110)
        #expect(DesktopReadability.bounded(1000) == 120)
    }

    @Test(arguments: [1,2,3]) func zonesRespectLauncher(_ number: Int) throws {
        let space = try display(number)
        let tests: [(WindowSnapZone, Int, Int)] = [
            (.left, 1, 450), (.right, 1469, 450), (.topLeft, 2, 950), (.bottomLeft, 4, 4),
            (.topRight, 1467, 950), (.bottomRight, 1467, 4),
            (.first, 200, 850), (.middle, 750, 850), (.last, 1200, 950)]
        for (zone, x, y) in tests {
            #expect(WindowSnapZone.zone(at: CGPoint(x: x, y: y), in: space) == zone)
            let frame = try #require(zone.frame(in: space))
            #expect(space.area.contains(frame))
            #expect(frame.maxY <= 850)
        }
        #expect(WindowSnapZone.zone(at: CGPoint(x: 650, y: 400), in: space) == nil)
        #expect(WindowSnapZone.zone(at: CGPoint(x: 1471, y: 450), in: space) == nil)
    }

    @Test func snapRequiresMovingSameWindowOnSameDesktop() throws {
        let space = try display(), other = try display(2)
        func window(x: CGFloat, width: CGFloat = 600, id: Int = 1) -> DesktopWindow {
            DesktopWindow(pid: 24, id: id, bundle: "test", index: 0, frame: CGRect(x: x, y: 300, width: width, height: 310))
        }
        let start = CGPoint(x: 610, y: 600), end = CGPoint(x: 8, y: 600)
        let drag = WindowDrag(initial: window(x: 500), start: start, space: space)
        #expect(drag.destination(window(x: -102), point: end, space: space) == space.halves[0])
        #expect(drag.destination(window(x: -102), point: end, space: other) == nil)
        #expect(drag.destination(window(x: -102, width: 560), point: end, space: space) == nil)
        #expect(drag.destination(window(x: -102, id: 2), point: end, space: space) == nil)
        #expect(drag.destination(window(x: 500), point: end, space: space) == nil)
    }

    @Test func quietRecoveryIgnoresParkedDocksAndAmbiguity() {
        var recovery = PanelRecovery()
        let start = Date()
        for state in [DesktopPanelState.parked, .visible, .moving, .hidden] {
            for t in 0..<16 {
                let sample = DesktopHealthSample(desktop: 2, fullScreen: false, attached: [false,true,true],
                                                 launcher: .visible, dock: state)
                let eligible = recovery.consider(sample, at: start.addingTimeInterval(Double(t)), enabled: true)
                #expect(!eligible)
            }
        }
        for t in 0..<16 {
            let sample = DesktopHealthSample(desktop: nil, fullScreen: true, attached: [nil,nil,nil], launcher: .missing, dock: .missing)
            let eligible = recovery.consider(sample, at: start.addingTimeInterval(Double(t)), enabled: true)
            #expect(!eligible)
        }
    }

    @Test func quietRecoveryBoundedAndDebounced() {
        var recovery = PanelRecovery()
        let missing = DesktopHealthSample(desktop: 2, fullScreen: false, attached: [true,false,true], launcher: .visible, dock: .missing)
        let now = Date()
        var attempts = [Int]()
        for t in 0..<440 {
            let enabled = t >= 20 && t % 100 != 0
            if recovery.consider(missing, at: now.addingTimeInterval(Double(t)), enabled: enabled) {
                recovery.attempted(at: now.addingTimeInterval(Double(t)), accepted: true)
                attempts.append(t)
            }
        }
        #expect(attempts == [28, 118, 209])
        #expect(attempts.count <= 3)
    }

    @Test func rejectedRecoveryCanRetryOnceSafe() {
        var policy = PanelRecovery()
        let sample = DesktopHealthSample(desktop: 1, fullScreen: false, attached: [false,true,true],
                                         launcher: .missing, dock: .parked)
        let start = Date()
        var times = [Int]()
        for tick in 0...32 {
            let now = start.addingTimeInterval(Double(tick))
            if policy.consider(sample, at: now, enabled: true) {
                times.append(tick)
                policy.attempted(at: now, accepted: tick > 8)
            }
        }
        #expect(times == [8,16])
    }

    @MainActor @Test func restoreKeepsLoginAndOriginalPictures() throws {
        let active = Data(#"{"version":1,"original":{"menuBarVisible":true,"mascotVisible":false,"mascotCorner":"bottomRight","applications":[]},"current":{"menuBarVisible":true,"mascotVisible":false,"mascotCorner":"bottomRight","applications":[],"launchAtLogin":true}}"#.utf8)
        let desired = try DesktopFeaturesController.snapshotPreferences(nil, preserving: active)
        let dataForPreferences = try #require(desired)
        let json = try #require(try JSONSerialization.jsonObject(with: dataForPreferences) as? [String: Any])
        #expect((json["current"] as? [String: Any])?["launchAtLogin"] as? Bool == true)
        #expect((json["original"] as? [String: Any])?["menuBarVisible"] as? Bool == true)
        let wallpapers = Data(#"{"enabled":true,"desktops":[{"picture":"photo","original":{"path":"saved"},"applied":"photo"},{},{}]}"#.utf8)
        let data = try WorkspaceSnapshots.selectedPictures(nil, keeping: wallpapers)
        let merged = try JSONDecoder().decode(DesktopWallpapers.self, from: data)
        #expect(merged.desktops[0].original?.path == "saved")
        #expect(merged.desktops[0].applied == "photo")
        #expect(!merged.enabled)
    }

    @MainActor @Test func snapshotsRestoreSelectedSettingsOnlyAndPreserveSafetyCopy() throws {
        let domain = "test.profiles." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: domain))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            prefs.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
        let file = root.appendingPathComponent("appearance.json")
        let privateFile = root.appendingPathComponent("search-history.json")
        let before = Data(#"{"appearance":"dark"}"#.utf8)
        let after = Data(#"{"appearance":"light"}"#.utf8)
        try before.write(to: file)
        prefs.set(110, forKey: DesktopReadability.key)
        prefs.set("old", forKey: "QuickClipboardEnabled")
        let store = WorkspaceSnapshots(root: root, defaults: prefs, domain: domain)
        store.launch()
        let original = try #require(store.list().first)
        try after.write(to: file)
        try after.write(to: privateFile)
        prefs.set(120, forKey: DesktopReadability.key)
        prefs.set(true, forKey: "LauncherStrip.compact")
        prefs.set("new", forKey: "QuickClipboardEnabled")
        try store.schedule(original)
        #expect(try Data(contentsOf: file) == after)
        #expect(throws: (any Error).self) { try store.remove(original) }
        store.launch()
        #expect(store.pendingID == nil)
        #expect(try Data(contentsOf: file) == before)
        #expect(try Data(contentsOf: privateFile) == after)
        #expect(prefs.integer(forKey: DesktopReadability.key) == 110)
        #expect(prefs.object(forKey: "LauncherStrip.compact") == nil)
        #expect(prefs.string(forKey: "QuickClipboardEnabled") == "new")
        let backup = try #require(store.list().first(where: { $0.label == "Before restore" }))
        try store.schedule(backup)
        store.launch()
        #expect(try Data(contentsOf: file) == after)
        #expect(prefs.integer(forKey: DesktopReadability.key) == 120)
    }

    @MainActor @Test func snapshotsRejectSymlinksAndUnsupportedEntries() throws {
        let domain = "test.badprofiles." + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        let prefs = try #require(UserDefaults(suiteName: domain))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceSnapshots(root: root, defaults: prefs, domain: domain)
        let path = root.appendingPathComponent("features.json")
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: root.appendingPathComponent("other"))
        #expect(throws: (any Error).self) { try store.save("Unsafe") }
        #expect(!WorkspaceSnapshots.includes("QuickClipboardEnabled"))
        #expect(!WorkspaceSnapshots.includes("NSWindow Frame Main"))
    }
}
