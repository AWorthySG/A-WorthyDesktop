import Foundation

/// Keep only aggregates. One sustained problem counts once until recovery.
struct DesktopDiagnostics {
    private var highCPU: Date?
    private var highMemory: Date?
    private var lastSample: Date?
    private var missingSince = [Int: Date]()
    private var outstanding = Set<Int>()

    mutating func record(in report: inout DesktopHealthReport, at date: Date, barsEnabled: Bool) {
        if let lastSample, !(0...15).contains(date.timeIntervalSince(lastSample)) {
            highCPU = nil
            highMemory = nil
            missingSince.removeAll()
        }
        lastSample = date
        if let cpu = report.cpuPercent, cpu >= 25 { highCPU = highCPU ?? date } else { highCPU = nil }
        if let memory = report.memoryMB, memory >= 500 { highMemory = highMemory ?? date } else { highMemory = nil }
        report.highCPU = highCPU.map { date.timeIntervalSince($0) >= 30 } ?? false
        report.highMemory = highMemory.map { date.timeIntervalSince($0) >= 30 } ?? false
        guard barsEnabled else {
            missingSince.removeAll()
            outstanding.removeAll()
            return
        }
        for row in report.rows {
            let number = row.number
            let failed = row.launcher == false || row.attached == false || row.fullScreen == false
            guard failed else {
                missingSince[number] = nil
                if row.attached == true && row.launcher == true { outstanding.remove(number) }
                continue
            }
            let since = missingSince[number] ?? date
            missingSince[number] = since
            guard date.timeIntervalSince(since) >= 5, outstanding.insert(number).inserted else { continue }
            var counts = report.incidents ?? [0,0,0]
            if counts.count == 3, (1...3).contains(number) {
                counts[number-1] = min(999, max(0, counts[number-1]) + 1)
                report.incidents = counts
            }
        }
    }
}

public extension DesktopHealthReport {
    var complete: Bool {
        rows.map(\.number) == [1,2,3] && rows.allSatisfy {
            $0.attached == true && $0.launcher == true && $0.dockRevealed && $0.dockHidden && $0.fullScreen == true
        }
    }

    var advice: [String] {
        var result = [String]()
        if highCPU == true { result.append("A-Worthy used at least 25% of one CPU core for 30 seconds.") }
        if highMemory == true { result.append("A-Worthy used at least 500 MB for 30 seconds.") }
        for (i, count) in (incidents ?? []).prefix(3).enumerated() where count >= 2 {
            result.append("Desktop \(i+1) had \(count) separate panel issues. Try Repair bars if one is missing.")
        }
        return result
    }
}

extension InboxRenewalIndicator.Snapshot {
    public var quietWarning: String? {
        switch state {
        case .attention: return "Inbox renewal needs attention. See Companion for details."
        case .waiting: return "Inbox renewal is waiting to retry. Check the phone connection in Companion."
        default: return nil
        }
    }
}
