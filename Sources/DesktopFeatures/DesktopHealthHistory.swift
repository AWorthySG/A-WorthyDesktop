import Foundation

/// Only the latest results are kept. Never persist window IDs, names, screen
/// contents, app activity, input events, or a timeline of desktop switches.
public struct DesktopHealthRow: Codable, Equatable, Sendable {
    public let number: Int
    public internal(set) var attached: Bool?
    public internal(set) var launcher: Bool?
    public internal(set) var dockRevealed = false
    public internal(set) var dockHidden = false
    public internal(set) var fullScreen: Bool?
    public internal(set) var lastSeen: Date?
}

public struct DesktopHealthReport: Codable, Equatable, Sendable {
    public internal(set) var updated = Date.distantPast
    public internal(set) var rows = (1...3).map { DesktopHealthRow(number: $0) }
    public internal(set) var cpuPercent: Double?
    public internal(set) var memoryMB: Int?
    public internal(set) var renewalEnabled: Bool?
    public internal(set) var repairAttempts: Int?
    var highCPU: Bool?
    var highMemory: Bool?
    var incidents: [Int]?
    var build = ""
}

enum DesktopPanelState: Equatable, Sendable {
    case visible, hidden, parked, missing, moving
}

struct DesktopHealthSample: Equatable, Sendable {
    let desktop: Int?
    let fullScreen: Bool
    let attached: [Bool?]
    let launcher: DesktopPanelState
    let dock: DesktopPanelState
}

struct DesktopHealthHistory {
    var report = DesktopHealthReport()
    private var previous: DesktopHealthSample?
    private var began = Date.distantPast
    private var last = Date.distantPast
    private var visit: Int?
    private var lastOrdinary = Date.distantPast
    private var fullScreenOrigin: Int?
    private var revealedHere = false
    private var barSince = Date.distantPast
    private var dockSince = Date.distantPast

    mutating func observe(_ sample: DesktopHealthSample, at date: Date) {
        defer { previous = sample; last = date }
        report.updated = date
        let gap = date.timeIntervalSince(last)
        if gap > 15 || gap < 0 {
            previous = nil
            visit = nil
            fullScreenOrigin = nil
            lastOrdinary = .distantPast
            revealedHere = false
        }
        let changed = previous == nil || previous?.fullScreen != sample.fullScreen
            || previous?.desktop != sample.desktop
        if changed {
            began = date
            revealedHere = false
            if sample.fullScreen {
                // A full-screen Space has no desktop number. Only link it to
                // a desktop we actually saw immediately before this transition.
                fullScreenOrigin = date.timeIntervalSince(lastOrdinary) <= 4 ? visit : nil
                visit = nil
            } else {
                if let desktop = sample.desktop, desktop != visit { visit = nil }
                fullScreenOrigin = nil
            }
        }
        if changed || sample.launcher != previous?.launcher { barSince = date }
        if changed || sample.dock != previous?.dock { dockSince = date }
        if sample.attached.count == 3 {
            for i in 0..<3 {
                // Missing information and partial attachment are distinct.
                report.rows[i].attached = sample.attached[i]
            }
        }
        let settled = date.timeIntervalSince(began) >= 1.1
        let barStable = date.timeIntervalSince(barSince) >= 0.35
        let dockStable = date.timeIntervalSince(dockSince) >= 0.35
        if sample.fullScreen {
            guard settled, let origin = fullScreenOrigin, barStable, dockStable else { return }
            if sample.launcher == .hidden && sample.dock == .hidden {
                report.rows[origin - 1].fullScreen = true
            } else if date.timeIntervalSince(began) >= 2.0 &&
                        (sample.launcher == .visible || sample.dock == .visible) {
                report.rows[origin - 1].fullScreen = false
            }
            return
        }
        guard let number = sample.desktop else { return }
        guard (1...3).contains(number) else { visit = nil; return }
        guard settled else { return }
        visit = number
        lastOrdinary = date
        let i = number - 1
        report.rows[i].lastSeen = date
        if barStable {
            if sample.launcher == .visible {
                report.rows[i].launcher = true
            } else if sample.launcher == .missing && date.timeIntervalSince(barSince) >= 3 {
                report.rows[i].launcher = false
            }
            // The bar intentionally steps aside for the pointer. A fade
            // or a partially animated panel is not a failure.
        }
        guard dockStable else { return }
        if sample.dock == .visible {
            revealedHere = true
            report.rows[i].dockRevealed = true
        } else if sample.dock == .parked, revealedHere {
            report.rows[i].dockHidden = true
        }
    }
}
