import Foundation

@MainActor
public enum DesktopHealthMonitor {
    private static let root = URL.applicationSupportDirectory.appendingPathComponent("A-Worthy Desktop")
    private static let directory = root.appendingPathComponent("Desktop Monitor")
    private static let flag = directory.appendingPathComponent("enabled")
    private static let result = directory.appendingPathComponent("results.json")
    private static let summary = directory.appendingPathComponent("Desktop checks.md")
    private static var running: Task<Void, Never>?
    private static var history = DesktopHealthHistory()
    private static var diagnostics = DesktopDiagnostics()
    public static var stopWhenComplete: Bool {
        get { !UserDefaults.standard.bool(forKey: "DesktopMonitorContinuous") }
        set { UserDefaults.standard.set(!newValue, forKey: "DesktopMonitorContinuous") }
    }
    private static var dockEnabled: @MainActor () -> Bool = { true }
    private static var recovery = PanelRecovery()
    private static var repair: (@MainActor (Int) -> Bool)?
    public static var automaticRecovery: Bool {
        get { UserDefaults.standard.object(forKey: "WorkspaceAutoRecovery") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "WorkspaceAutoRecovery") }
    }
    private static var target: pid_t = getpid()
    private static var build = ""
    private static var launcherEnabled: @MainActor () -> Bool = { true }
    private static var lastSave = Date.distantPast
    private static var lastRows: [DesktopHealthRow] = []

    public static var isEnabled: Bool { FileManager.default.fileExists(atPath: flag.path) }

    public static func start(repair: (@MainActor (Int) -> Bool)? = nil, dockEnabled: @escaping @MainActor () -> Bool = { true }, launcherEnabled: @escaping @MainActor () -> Bool) {
        self.repair = repair
        self.dockEnabled = dockEnabled
        self.launcherEnabled = launcherEnabled
        watch(pid: getpid(), version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    }

    static func watch(pid: pid_t, version: String) {
        target = pid
        build = version
        if let data = try? Data(contentsOf: result),
           let saved = try? JSONDecoder().decode(DesktopHealthReport.self, from: data),
           saved.rows.map(\.number) == [1, 2, 3], saved.build == version,
           (0..<86400).contains(Date().timeIntervalSince(saved.updated)) {
            history.report = saved
        }
        if isEnabled { resume() }
    }

    public static func report() -> DesktopHealthReport? {
        history.report.updated == .distantPast ? nil : history.report
    }

    public static func setEnabled(_ enabled: Bool) {
        if enabled {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])
                try Data().write(to: flag, options: .atomic)
                resume()
            } catch { return }
        } else {
            try? FileManager.default.removeItem(at: flag)
            running?.cancel()
            running = nil
        }
    }

    public static func reset() {
        history = DesktopHealthHistory()
        diagnostics = DesktopDiagnostics()
        lastRows = []
        lastSave = .distantPast
        for file in [result, summary] { try? FileManager.default.removeItem(at: file) }
    }

    private static func resume() {
        guard running == nil else { return }
        let reader = DesktopHealthReader(pid: target, root: root)
        running = Task(priority: .utility) {
            while !Task.isCancelled {
                var interval = 3.0
                if let reading = await reader.read(), !Task.isCancelled {
                    let now = Date()
                    let sample = reading.sample
                    if now.timeIntervalSince(history.report.updated) >= 86400 {
                        history = DesktopHealthHistory()
                        diagnostics = DesktopDiagnostics()
                    }
                    history.observe(sample, at: now)
                    if !launcherEnabled() {
                        for i in history.report.rows.indices { history.report.rows[i].launcher = nil }
                    }
                    history.report.build = build
                    history.report.memoryMB = reading.memoryMB
                    history.report.cpuPercent = reading.cpuPercent
                    history.report.renewalEnabled = reading.renewal
                    diagnostics.record(in: &history.report, at: now, barsEnabled: launcherEnabled() && dockEnabled())
                    let eligible = target == getpid() && automaticRecovery && dockEnabled() && launcherEnabled()
                    if recovery.consider(sample, at: now, enabled: eligible),
                       let number = sample.desktop {
                        let accepted = repair?(number) == true
                        recovery.attempted(at: now, accepted: accepted)
                        if accepted {
                            history.report.repairAttempts = (history.report.repairAttempts ?? 0) + 1
                            saveIfNeeded(now: now, force: true)
                        }
                    }
                    if stopWhenComplete && history.report.complete {
                        saveIfNeeded(now: now, force: true)
                        setEnabled(false)
                        return
                    }
                    saveIfNeeded(now: now)
                    // Coalesce idle checks. Sample more often until the Dock has
                    // risen and hidden on this desktop, or while settling a switch.
                    if let number = sample.desktop, (1...3).contains(number) {
                        let row = history.report.rows[number - 1]
                        interval = row.dockHidden || sample.dock == .missing ? 1.6 : 0.65
                    } else { interval = 0.8 }
                }
                do { try await Task.sleep(for: .seconds(interval), tolerance: .milliseconds(100)) }
                catch { return }
            }
        }
    }

    private static func saveIfNeeded(now: Date, force: Bool = false) {
        let report = history.report
        let statuses = report.rows.map { row in
            var item = row
            item.lastSeen = nil
            return item
        }
        let elapsed = now.timeIntervalSince(lastSave)
        guard force || elapsed >= 60 || (elapsed >= 2 && lastRows != statuses) else { return }
        do {
            try JSONEncoder().encode(report).write(to: result, options: .atomic)
            try Data(report.text.utf8).write(to: summary, options: .atomic)
            lastSave = now
            lastRows = statuses
        } catch { return } // Keep in-memory results available if the disk is unavailable.
    }
}

extension DesktopHealthReport {
    var text: String {
        func label(_ check: Bool?) -> String {
            guard let check else { return "Waiting" }
            return check ? "Passed" : "Check"
        }
        var lines = ["# A-Worthy Desktop checks", "",
                     "Updated " + updated.formatted(date: .abbreviated, time: .standard), "",
                     "| Desktop | Assigned | Launcher | Dock appeared | Dock hid again | Full screen |",
                     "| --- | --- | --- | --- | --- | --- |"]
        let names = ["Teaching", "Development", "Administration"]
        for (row, name) in zip(rows, names) {
            let up = row.dockRevealed ? "Passed" : "Waiting"
            let down = row.dockHidden ? "Passed" : "Waiting"
            lines.append("| \(row.number) · \(name) | \(label(row.attached)) | \(label(row.launcher)) | \(up) | \(down) | \(label(row.fullScreen)) |")
        }
        lines += ["", "Assigned means macOS lists both panels on that desktop. A Dock cycle requires a visible Dock followed by a hidden Dock on the same visit. Full screen checks whether both panels disappeared. Waiting means there is no conclusive observation yet.", ""]
        if let cpuPercent, let memoryMB {
            lines.append("A-Worthy Desktop used \(String(format: "%.1f", cpuPercent))% CPU over the last sample and \(memoryMB) MB of memory.")
        }
        if let renewalEnabled { lines.append(renewalEnabled ? "Inbox renewal is configured." : "Inbox renewal is paused.") }
        if let repairAttempts { lines.append("Quiet bar repairs attempted: \(repairAttempts).") }
        if complete { lines.append("All three desktop checklists passed.") }
        lines.append(contentsOf: advice)
        return lines.joined(separator: "\n") + "\n"
    }
}
