import CoreGraphics
import Foundation
import Testing
@testable import DesktopFeatures

struct WindowProjectTests {
    private let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
    private let visible = CGRect(x: 0, y: 0, width: 1470, height: 924)
    private let launcher = CGRect(x: 0, y: 856, width: 1470, height: 60)

    @Test func preservePreviouslyOpenAndManuallyArrangedWindows() {
        var policy = NewWindowPolicy()
        policy.start(existing: [101, 102])
        let existing = policy.allow(101, onlyNew: true)
        let first = policy.allow(103, onlyNew: true)
        let second = policy.allow(103, onlyNew: true)
        policy.start(existing: [])
        let afterWake = policy.allow(103, onlyNew: true)
        let unknownID = policy.allow(nil, onlyNew: true)
        let repeated = policy.allow(101, onlyNew: false)
        #expect(!existing && first && !second)
        #expect(!afterWake && !unknownID && repeated)
    }

    @Test(arguments: [1, 2, 3])
    func splitHonoursLauncherAndDock(desktop: Int) throws {
        for dock: CGFloat in [0, 85] {
            let screen = CGRect(x: 0, y: dock, width: visible.width, height: visible.height - dock)
            let result = try #require(WindowArea(desktop: desktop, mainTop: display.maxY,
                                                 display: display, visible: screen, launcher: launcher))
            let pair = result.halves
            #expect(result.desktop == desktop)
            #expect(pair[0].minY == dock)
            #expect(pair[0].maxY == launcher.minY - 6)
            #expect(pair[1].minX - pair[0].maxX == 8)
            #expect(pair[1].maxX == display.maxX)
            #expect(pair[0].width == pair[1].width)
        }
    }

    @Test func noPlacementOnUnknownDesktopOrNoRoom() {
        #expect(WindowArea(desktop: nil, mainTop: 956, display: display, visible: visible, launcher: launcher) == nil)
        #expect(WindowArea(desktop: 1, mainTop: 956, display: display, visible: visible, launcher: display) == nil)
    }

    @Test func restoreTracksIdentityAndAppAndScalesToNewDisplay() throws {
        let area = try #require(WindowArea(desktop: 1, mainTop: 956, display: display, visible: visible, launcher: launcher))
        let first = DesktopWindow(pid: 101, id: 51, bundle: "mock", index: 0, frame: area.halves[0])
        let second = DesktopWindow(pid: 101, id: 52, bundle: "mock", index: 1, frame: area.halves[1])
        let saved = [first, second].map { SavedWindow($0, in: area.area) }
        let reordered = [DesktopWindow(pid: 101, id: 52, bundle: "mock", index: 0, frame: display),
                         DesktopWindow(pid: 101, id: 51, bundle: "mock", index: 1, frame: display)]
        let plan = area.restore(saved, to: reordered, ids: [51, 52])
        #expect(plan.map { $0.0.id } == [51, 52])
        #expect(plan.map { $0.1 } == area.halves)
        let otherApp = DesktopWindow(pid: 102, id: 51, bundle: "another", index: 0, frame: display)
        #expect(area.restore(saved, to: [otherApp], ids: [51, 52]).isEmpty)
        let smaller = CGRect(x: 45, y: 10, width: 1000, height: 630)
        #expect(saved.allSatisfy { smaller.contains($0.frame(in: smaller)) })
        let oversized = SavedWindow(otherApp, in: area.area)
        #expect(oversized.frame(in: smaller) == smaller)
    }

    @Test func restrictProjectLinksToWebAndLocalDevelopment() {
        for unsafe in ["file:///tmp/x", "javascript:alert(0)", "https://me:secret@example.org", "http://remote.example", "http://localhost.evil"] {
            #expect(WindowProjectTarget.website(unsafe) == nil)
        }
        #expect(WindowProjectTarget.website(" https://example.org/project ")?.title == "example.org/project")
        #expect(WindowProjectTarget.website("http://localhost:8080") != nil)
    }

    @Test func persistSettingsAndRejectAmbiguousNames() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "layouts.json")
        let target = try #require(WindowProjectTarget.website("https://example.org"))
        let project = NamedWindowProject(name: "Example", targets: [target])
        var settings = WindowProjectSettings(projects: [project])
        settings.excluded["org.example"] = "Example"
        let window = DesktopWindow(pid: 1, id: 50, bundle: "test", index: 0, frame: visible)
        settings.layouts[2] = [SavedWindow(window, in: visible)]
        #expect(settings.valid(project))
        #expect(!settings.valid(NamedWindowProject(name: " example  ", targets: [target])))
        #expect(!settings.valid(NamedWindowProject(name: "Missing")))
        try settings.save(to: file)
        let data = try Data(contentsOf: file)
        #expect(try JSONDecoder().decode(WindowProjectSettings.self, from: data) == settings)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }
}
