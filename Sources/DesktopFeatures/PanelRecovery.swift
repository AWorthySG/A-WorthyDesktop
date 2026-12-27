import Foundation

/// Consider only live evidence on a known ordinary desktop. During auto-hide the
/// parked Dock is healthy. The launcher's intentional fade is also healthy.
struct PanelRecovery {
    private var since: Date?
    private var prior: Date?
    private var desktop: Int?
    private var count = 0
    private var attempted = false
    private var repairs: [Date] = []

    mutating func consider(_ sample: DesktopHealthSample, at now: Date, enabled: Bool) -> Bool {
        let gap = prior.map { now.timeIntervalSince($0) } ?? .infinity
        prior = now
        let changed = desktop != sample.desktop || !(0...5).contains(gap)
        desktop = sample.desktop
        let active = sample.desktop.flatMap { (1...3).contains($0) ? $0 : nil }
        let lostRegistration = active.map { number in
            sample.attached.count == 3 && sample.attached[number - 1] == false
        } ?? false
        let bad = enabled && active != nil && !sample.fullScreen
            && sample.dock != .moving && sample.launcher != .moving
            && (sample.dock == .missing || sample.launcher == .missing || lostRegistration)
        if changed || !bad {
            since = nil
            count = 0
            attempted = false
        }
        guard bad else { return false }
        since = since ?? now
        count += 1
        repairs.removeAll { now.timeIntervalSince($0) >= 3600 }
        guard !attempted, count >= 4, let since, now.timeIntervalSince(since) >= 8,
              repairs.count < 3, repairs.last.map({ now.timeIntervalSince($0) >= 90 }) ?? true else { return false }
        return true
    }

    mutating func attempted(at now: Date, accepted: Bool) {
        if accepted {
            repairs.append(now)
            attempted = true
        } else {
            // A click or a Space transition can briefly make repair unsafe.
            since = now
            count = 0
        }
    }
}
