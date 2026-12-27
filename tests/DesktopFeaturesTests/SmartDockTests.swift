import AppKit
import Testing
@testable import DesktopFeatures

struct SmartDockTests {
    private let screen = CGRect(x: 100, y: 50, width: 1470, height: 956)
    private let panel = CGRect(x: 400, y: 50, width: 870, height: 114)

    @Test func edgeUsesSensitivityAndRejectsOtherScreens() {
        var edge = DockEdgeTracker()
        for sensitivity in DockEdgeDepth.allCases {
            for (x, y, expected) in [(101.0, 49.0, false), (99, 50, false), (1570, 50, false),
                                     (150, 50, true), (200, 50 + sensitivity.points, true),
                                     (200, 51 + sensitivity.points, false)] {
                #expect(edge.shouldShow(revealed: false, point: CGPoint(x: x, y: y), screen: screen,
                                        panel: panel, menuOpen: false, sensitivity: sensitivity, grace: .normal,
                                        now: 0) == expected)
            }
        }
    }

    @Test func hideGraceResetsOnMenuAndReentry() {
        var edge = DockEdgeTracker()
        func remains(_ time: TimeInterval, y: CGFloat = 250, menu: Bool = false) -> Bool {
            edge.shouldShow(revealed: true, point: CGPoint(x: 500, y: y), screen: screen, panel: panel,
                            menuOpen: menu, sensitivity: .normal, grace: .normal, now: time)
        }
        #expect(remains(0))
        #expect(remains(0.3))
        #expect(remains(0.35, y: 180))
        #expect(remains(0.5))
        #expect(remains(1, menu: true))
        #expect(remains(3))
        #expect(remains(3.3))
        #expect(!remains(3.41))
        #expect(remains(4, y: 50))
        #expect(remains(4.5))
    }

    @Test @MainActor func smartDockPreferencesSurviveRelaunch() throws {
        let suite = "aworthy.smartdock.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unknown", forKey: "WorkspaceHideDelay")
        let first = WorkspacePreferences(defaults: defaults)
        #expect(first.grace == .normal)
        #expect(first.showsHandle && first.showsShelfCount)
        first.sensitivity = .easy
        first.grace = .relaxed
        first.showsHandle = false
        first.showsShelfCount = false
        let next = WorkspacePreferences(defaults: defaults)
        #expect(next.grace == .relaxed)
        #expect(next.sensitivity == .easy)
        #expect(!next.showsHandle && !next.showsShelfCount)
    }

    @Test @MainActor func shelfAcceptsReferencesWithoutOpeningAWindow() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let valid = directory.appendingPathComponent("Draft 2.txt")
        let partial = directory.appendingPathComponent("Partial.crdownload")
        let link = directory.appendingPathComponent("Link.txt")
        try Data("Draft".utf8).write(to: valid)
        try Data().write(to: partial)
        try fm.createSymbolicLink(at: link, withDestinationURL: valid)
        let inbox = InboxPresentation()
        inbox.collectFromDock([valid, valid, directory, link, partial])
        for _ in 0..<100 where inbox.tools.shelf.files.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(inbox.tools.shelf.files.map(\.url) == [valid])
        #expect(try Data(contentsOf: valid) == Data("Draft".utf8))
        #expect(!inbox.scanning)
    }
}
