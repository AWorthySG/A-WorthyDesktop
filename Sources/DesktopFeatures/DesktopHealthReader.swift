import AppKit
import Darwin

/// These queries are isolated from the main thread. No Accessibility requests,
/// screen capture, input monitoring, window manipulation or network operations.
actor DesktopHealthReader {
    typealias Record = [String: Any]
    struct Reading: Sendable {
        let sample: DesktopHealthSample
        let cpuPercent: Double?
        let memoryMB: Int?
        let renewal: Bool?
    }

    private var previousCPU: (time: TimeInterval, ticks: UInt64)?
    private let pid: pid_t
    private let root: URL
    init(pid: pid_t, root: URL) {
        self.pid = pid
        self.root = root
    }

    private func usage() -> (Double?, Int?) {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return (nil, nil) }
        let time = ProcessInfo.processInfo.systemUptime
        let ticks = info.pti_total_user + info.pti_total_system
        defer { previousCPU = (time, ticks) }
        let memory = Int(info.pti_resident_size / 1_048_576)
        guard let prior = previousCPU, time - prior.time > 0.1, ticks >= prior.ticks else { return (nil, memory) }
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let seconds = Double(ticks - prior.ticks) * Double(base.numer) / Double(base.denom) / 1e9
        return (100 * seconds / (time - prior.time), memory)
    }

    func read() -> Reading? {
        guard !Task.isCancelled, CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let config = CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString,
                                                      "com.apple.spaces" as CFString) as? Record,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [Record],
              !windows.isEmpty else { return nil }
        let sample = Self.sample(config: config, windows: windows, pid: pid, screen: CGDisplayBounds(CGMainDisplayID()))
        let (cpu, memory) = usage()
        let renewalFolder = root.appendingPathComponent("InboxRenewal")
        let files = FileManager.default
        let configured = files.fileExists(atPath: renewalFolder.appendingPathComponent("config.json").path)
        let paused = files.fileExists(atPath: renewalFolder.appendingPathComponent("paused").path)
        return Reading(sample: sample, cpuPercent: cpu, memoryMB: memory, renewal: configured ? !paused : nil)
    }

    /// Nothing from an unrelated app other than the set of visible window numbers
    /// is used to determine the current desktop. Never use the stale Current Space key.
    static func sample(config: Record, windows: [Record], pid: pid_t, screen: CGRect) -> DesktopHealthSample {
        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow)) + 1
        var ids = Set<Int>()
        var bar = [(Int, DesktopPanelState)](), dock = [(Int, DesktopPanelState)]()
        for row in windows {
            guard let layer = row[kCGWindowLayer as String] as? Int,
                  let id = row[kCGWindowNumber as String] as? Int else { continue }
            if layer <= desktopLevel || layer == 0 { ids.insert(id) }
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid, layer == 2 || layer == dockLevel,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 270, frame.height > 30,
                  let alpha = row[kCGWindowAlpha as String] as? Double else { continue }
            let status: DesktopPanelState
            if alpha <= 0.01 { status = .hidden }
            else if frame.minY >= screen.maxY { status = .parked }
            else if alpha >= 0.98 && screen.contains(frame) { status = .visible }
            else { status = .moving }
            if layer == dockLevel { dock.append((id, status)) } else { bar.append((id, status)) }
        }
        let full = DesktopSpaceObserver.hasVisibleFullScreen(in: config) { windows }
        let active = full ? nil : DesktopSpaceObserver.number(in: config, visibleIDs: ids)
        let panels = [bar, dock].compactMap { $0.count == 1 ? $0.first?.0 : nil }
        return DesktopHealthSample(desktop: active, fullScreen: full,
            attached: attachment(in: config, panels: Set(panels)),
            launcher: bar.count > 1 ? .moving : bar.first?.1 ?? .missing,
            dock: dock.count > 1 ? .moving : dock.first?.1 ?? .missing)
    }

    static func attachment(in config: Record, panels: Set<Int>) -> [Bool?] {
        let unknown: [Bool?] = [nil, nil, nil]
        guard panels.count == 2,
              let monitors = (config["Management Data"] as? Record)?["Monitors"] as? [Record],
              let main = monitors.first(where: { $0["Display Identifier"] as? String == "Main" })
                      ?? (monitors.count == 1 ? monitors.first : nil),
              let spaces = main["Spaces"] as? [Record],
              let properties = config["Space Properties"] as? [Record] else { return unknown }
        let desktops = spaces.filter { $0["type"] as? Int == 0 }.prefix(3)
        let names = desktops.compactMap { $0["uuid"] as? String }
        guard names.count == desktops.count, Set(names).count == names.count else { return unknown }
        var ids = [Set<Int>]()
        for name in names {
            let matches = properties.filter { $0["name"] as? String == name }
            guard matches.count == 1, let numbers = matches.first?["windows"] as? [Int] else { return unknown }
            ids.append(panels.intersection(numbers))
        }
        // Window server registration may not have reached preferences yet.
        guard Set(ids.flatMap { $0 }) == panels else { return unknown }
        return (0..<3).map { $0 < ids.count ? ids[$0] == panels : nil }
    }
}
