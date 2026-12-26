import Foundation
import Testing
@testable import DesktopFeatures

/// Advance a simulated clock without creating windows or waiting for a Space change.
private struct HealthTimeline {
    private var history = DesktopHealthHistory()
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    var report: DesktopHealthReport { history.report }

    mutating func skip(_ seconds: TimeInterval) {
        time.addTimeInterval(seconds)
    }

    mutating func observe(_ desktop: Int?, fullScreen: Bool = false,
                          attached: [Bool?] = [true, true, true],
                          launcher: DesktopPanelState = .visible,
                          dock: DesktopPanelState = .parked, samples: Int = 8) {
        let sample = DesktopHealthSample(desktop: desktop, fullScreen: fullScreen, attached: attached,
                                         launcher: launcher, dock: dock)
        for _ in 0..<samples {
            history.observe(sample, at: time)
            time.addTimeInterval(0.6)
        }
    }
}

@Suite struct DesktopHealthTests {
    @Test func attachmentAloneDoesNotProveThatAPanelAppeared() {
        var timeline = HealthTimeline()
        timeline.observe(2)
        let rows = timeline.report.rows
        #expect(rows.map(\.number) == [1, 2, 3])
        #expect(rows.map(\.attached) == [true, true, true])
        #expect(rows.map(\.launcher) == [nil, true, nil])
        #expect(rows.map { $0.lastSeen != nil } == [false, true, false])
        #expect(rows.allSatisfy { !$0.dockRevealed && !$0.dockHidden && $0.fullScreen == nil })
    }

    @Test func unknownMembershipIsDistinctFromConfirmedAbsence() {
        var timeline = HealthTimeline()
        timeline.observe(1, attached: [true, false, nil])
        #expect(timeline.report.rows.map(\.attached) == [true, false, nil])
    }

    @Test(arguments: [1, 2, 3])
    func dockMustFinishRevealingAndThenParkOnTheSameDesktop(_ number: Int) {
        var timeline = HealthTimeline()
        timeline.observe(number)
        timeline.observe(number, dock: .moving)
        #expect(!timeline.report.rows[number - 1].dockRevealed)
        timeline.observe(number, dock: .visible)
        #expect(timeline.report.rows[number - 1].dockRevealed)
        #expect(!timeline.report.rows[number - 1].dockHidden)
        timeline.observe(number, dock: .moving, samples: 1)
        timeline.observe(number, dock: .parked)
        #expect(timeline.report.rows.filter(\.dockHidden).map(\.number) == [number])
    }

    @Test func swipeAndReturnCannotCompleteAnEarlierReveal() {
        var timeline = HealthTimeline()
        timeline.observe(1)
        timeline.observe(1, dock: .visible)
        timeline.observe(nil, dock: .moving)
        timeline.observe(3, dock: .parked)
        timeline.observe(1, dock: .parked)
        #expect(timeline.report.rows.allSatisfy { !$0.dockHidden })
        #expect(timeline.report.rows[1].lastSeen == nil)
    }

    @Test func unknownDesktopCannotSupplyDockEvidence() {
        var timeline = HealthTimeline()
        timeline.observe(2)
        timeline.observe(nil, dock: .visible)
        timeline.observe(2, dock: .parked)
        #expect(timeline.report.rows.allSatisfy { !$0.dockRevealed && !$0.dockHidden })
    }

    @Test func intentionalLauncherFadeDoesNotCountAsAFailure() {
        var timeline = HealthTimeline()
        timeline.observe(3)
        timeline.observe(3, launcher: .hidden)
        #expect(timeline.report.rows[2].launcher == true)
    }

    @Test func sustainedMissingLauncherIsReportedUntilItReturns() {
        var timeline = HealthTimeline()
        timeline.observe(1)
        timeline.observe(1, launcher: .missing, samples: 2)
        #expect(timeline.report.rows[0].launcher == true)
        timeline.observe(1, launcher: .missing)
        #expect(timeline.report.rows[0].launcher == false)
        timeline.observe(1)
        #expect(timeline.report.rows[0].launcher == true)
    }

    @Test func fullScreenRequiresAnIdentifiableSourceDesktop() {
        var timeline = HealthTimeline()
        timeline.observe(nil, fullScreen: true, launcher: .hidden, dock: .hidden)
        #expect(timeline.report.rows.allSatisfy { $0.fullScreen == nil })
    }

    @Test func longObservationGapsCannotBridgeARevealOrIdentifyAFullScreenOrigin() {
        var timeline = HealthTimeline()
        timeline.observe(1, dock: .visible)
        timeline.skip(60)
        timeline.observe(1, dock: .parked)
        #expect(!timeline.report.rows[0].dockHidden)
        timeline.skip(60)
        timeline.observe(nil, fullScreen: true, launcher: .hidden, dock: .hidden)
        #expect(timeline.report.rows.allSatisfy { $0.fullScreen == nil })
    }

    @Test func fullScreenChecksBothPanelsAndDoesNotCountAsDockAutoHide() {
        var timeline = HealthTimeline()
        timeline.observe(3)
        timeline.observe(nil, fullScreen: true, launcher: .hidden, dock: .hidden)
        #expect(timeline.report.rows.map(\.fullScreen) == [nil, nil, true])
        #expect(!timeline.report.rows[2].dockHidden)
    }

    @Test func eitherPanelRemainingVisibleInFullScreenIsAnIssue() {
        for launcherVisible in [true, false] {
            var timeline = HealthTimeline()
            timeline.observe(2)
            timeline.observe(nil, fullScreen: true, launcher: launcherVisible ? .visible : .hidden,
                             dock: launcherVisible ? .hidden : .visible)
            #expect(timeline.report.rows.map(\.fullScreen) == [nil, false, nil])
        }
    }
}

@Suite struct DesktopHealthReaderTests {
    @Test func attachmentNeedsPositiveEvidenceOnEachOrdinaryDesktop() {
        let spaces: [[String: Any]] = [["type":0, "uuid":""], ["type":4, "uuid":"movie"],
                                       ["type":0, "uuid":"two"], ["type":0, "uuid":"three"]]
        func results(_ three: [Int], bar: Int = 11) -> [Bool?] {
            let cfg: [String: Any] = [
                "Management Data": ["Monitors": [["Display Identifier": "Main", "Spaces": spaces]]],
                "Space Properties": [["name":"", "windows":[11, 17]], ["name":"movie", "windows":[9]],
                                     ["name":"two", "windows":[11]], ["name":"three", "windows":three]]
            ]
            return DesktopHealthReader.attachment(in: cfg, panels: [bar, 17])
        }
        #expect(results([11, 17]) == [true, false, true])
        #expect(results([11, 9]) == [true, false, false])
        #expect(results([11, 17], bar: 15) == [nil, nil, nil])
    }

    @Test func aRapidChangeDoesNotAttributeFullScreenToAnEarlierDesktop() {
        var timeline = HealthTimeline()
        timeline.observe(1)
        timeline.observe(2, samples: 1)
        timeline.observe(nil, fullScreen: true, launcher: .hidden, dock: .hidden)
        #expect(timeline.report.rows.allSatisfy { $0.fullScreen == nil })
    }

    @Test func savedSummaryOnlyContainsAggregateResults() throws {
        var timeline = HealthTimeline()
        timeline.observe(3)
        timeline.observe(3, dock: .visible)
        timeline.observe(3, dock: .parked)
        let data = try JSONEncoder().encode(timeline.report)
        let restored = try JSONDecoder().decode(DesktopHealthReport.self, from: data)
        #expect(restored == timeline.report)
        #expect(restored.rows.count == 3)
        let value = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(value.keys).isSubset(of: ["rows","updated","memoryMB","cpuPercent","build","renewalEnabled"]))
        let rows = try #require(value["rows"] as? [[String: Any]])
        for row in rows {
            #expect(Set(row.keys).isSubset(of: ["attached","launcher","dockRevealed","dockHidden","fullScreen","number","lastSeen"]))
        }
        #expect(restored.text.contains("3 · Administration | Passed | Passed | Passed | Passed | Waiting"))
    }
}
