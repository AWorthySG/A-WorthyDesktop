import Foundation
import Testing
@testable import DesktopFeatures

@Suite struct WorkspaceUpgradeTests {
    @Test func commandsUnderstandCommonPhrases() {
        #expect(DesktopCommand.parse("Open today’s Economics worksheets") == .documents(0, "economics worksheets"))
        #expect(DesktopCommand.parse("show yesterday's Claude outputs") == .outputs(1, true, ""))
        #expect(DesktopCommand.parse("start teaching for 90 minutes") == .teach(90))
        #expect(DesktopCommand.parse("arrange   windows side by side") == .split)
        #expect(DesktopCommand.parse("find duplicate downloads") == .duplicates)
        #expect(DesktopCommand.parse("open SingaporeScape development", projects: ["SingaporeScape"]) == .project("SingaporeScape"))
        #expect(DesktopCommand.parse("open unknown development", projects: ["SingaporeScape"]) == nil)
        for sample in DesktopCommand.examples { #expect(DesktopCommand.parse(sample) != nil) }
    }

    @Test func commandsDoNotRunArbitraryActions() {
        for phrase in ["","stop", "open https://example.org", "start teaching for 0 min",
                       "start teaching for 481 minutes","arrange windows side by side && quit", "remove duplicates"] {
            #expect(DesktopCommand.parse(phrase) == nil)
        }
    }

    @Test func privacyStaysOnUntilAllAutomaticTriggersEnd() {
        var p = PrivacyPolicy()
        #expect(!p.active)
        p.update(lesson: true)
        #expect(p.active)
        p.update(mirror: true)
        p.update(lesson: false)
        #expect(p.active)
        p.update(mirror: false)
        #expect(!p.active)
        p.set(true)
        p.update(lesson: true)
        p.update(lesson: false)
        #expect(p.active)
    }

    @Test func privacyOverrideIsTemporaryAndDoesNotDisableNewTriggers() {
        var p = PrivacyPolicy()
        p.update(lesson: true)
        p.set(false)
        #expect(!p.active)
        p.update(mirror: true)
        #expect(p.active)
        p.update(lesson: false, mirror: false)
        #expect(!p.active)
        p.update(lesson: true, lessons: false)
        #expect(!p.active)
    }

    @Test func monitoringNeedsAllActualPasses() {
        var report = DesktopHealthReport()
        for i in report.rows.indices {
            report.rows[i].attached = true
            report.rows[i].launcher = true
            report.rows[i].dockRevealed = true
            report.rows[i].dockHidden = true
            #expect(!report.complete)
            report.rows[i].fullScreen = true
        }
        #expect(report.complete)
        report.rows[2].launcher = nil
        #expect(!report.complete)
    }

    @Test func sustainedWarningsExpireAndRepeatedFailuresDoNotAccumulatePerPoll() {
        var d = DesktopDiagnostics()
        var r = DesktopHealthReport()
        r.rows[0].attached = false
        r.cpuPercent = 41
        r.memoryMB = 525
        func step(_ second: Double) {
            d.record(in: &r, at: Date(timeIntervalSince1970: second), barsEnabled: true)
        }
        step(0)
        step(5)
        step(15)
        step(25)
        #expect(r.advice.isEmpty)
        step(31)
        #expect(r.advice.count == 2)
        #expect(r.incidents == [1,0,0])
        r.cpuPercent = 1
        r.memoryMB = 40
        r.rows[0].attached = true
        r.rows[0].launcher = true
        step(32)
        #expect(r.advice.isEmpty)
        r.rows[0].launcher = false
        step(33)
        step(40)
        #expect(r.incidents == [2,0,0])
        #expect(r.advice.count == 1)
    }

    @Test func sleepAndDisabledBarsCannotRaiseFalseWarnings() {
        var d = DesktopDiagnostics()
        var r = DesktopHealthReport()
        r.cpuPercent = 42
        r.rows[0].attached = false
        for stamp in [0,10,100,110] {
            d.record(in: &r, at: Date(timeIntervalSince1970: Double(stamp)), barsEnabled: false)
        }
        #expect(r.advice.isEmpty)
        #expect(r.incidents == nil)
    }
}
