import AppKit
import CoreGraphics

/// Detects ordinary desktops in Mission Control order. The saved "Current Space" value can
/// lag behind a swipe. Instead, use the IDs of windows that are actually visible right now.
/// The desktop background itself supplies a unique ID even when no apps are open there.
@MainActor
final class DesktopSpaceObserver: NSObject {
    private var onChange: (@MainActor (Int?) -> Void)?
    private var pending: Task<Void, Never>?
    private var last: Int?

    func start(_ onChange: @escaping @MainActor (Int?) -> Void) {
        stop()
        self.onChange = onChange
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(changed),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        last = Self.currentDesktop()
        if last == nil { changed() }
        onChange(last)
    }

    func stop() {
        pending?.cancel()
        pending = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        onChange = nil
        last = nil
    }

    @objc private func changed() {
        pending?.cancel()
        pending = Task { [weak self] in
            // During a transition windows from two desktops can be visible simultaneously.
            // Coalesce swipes and recheck once after the animation and preference update.
            for delay in [150, 650] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, let onChange else { return }
                let desktop = Self.currentDesktop()
                if desktop != last {
                    last = desktop
                    onChange(desktop)
                }
            }
        }
    }

    typealias Record = [String: Any]

    private static var configuration: Record? {
        CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString, "com.apple.spaces" as CFString) as? Record
    }

    private nonisolated static func mainSpaces(in configuration: Record, allowSingleMonitor: Bool = false) -> [Record]? {
        guard let management = configuration["Management Data"] as? Record,
              let monitors = management["Monitors"] as? [Record] else { return nil }
        let main = monitors.first { $0["Display Identifier"] as? String == "Main" }
            ?? (allowSingleMonitor && monitors.count == 1 ? monitors.first : nil)
        return main?["Spaces"] as? [Record]
    }

    static func hasPartialMembership(_ window: Int) -> Bool {
        guard window > 0, let configuration else { return false }
        return hasPartialMembership(window, in: configuration)
    }

    /// A panel can be on the active Space while missing from every other one.
    /// Only act on positive evidence of a partial registration. During a Dock
    /// restart the lists can be incomplete, or a new window may not appear yet.
    nonisolated static func hasPartialMembership(_ window: Int, in configuration: Record) -> Bool {
        guard let spaces = mainSpaces(in: configuration, allowSingleMonitor: true),
              let properties = configuration["Space Properties"] as? [Record] else { return false }
        let ordinary = spaces.filter { $0["type"] as? Int == 0 }
        let names = Set(ordinary.compactMap { $0["uuid"] as? String })
        guard names.count > 1, names.count == ordinary.count else { return false }

        var seen = Set<String>()
        var attached = 0
        for entry in properties {
            guard let name = entry["name"] as? String, names.contains(name) else { continue }
            guard seen.insert(name).inserted, let ids = entry["windows"] as? [Int] else { return false }
            if ids.contains(window) { attached += 1 }
        }
        return seen == names && attached > 0 && attached < names.count
    }

    static func hasVisibleFullScreen() -> Bool {
        guard let configuration else { return false }
        return hasVisibleFullScreen(in: configuration) {
            CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [Record] ?? []
        }
    }

    /// Another app's full-screen Space can appear before Current Space or Space Properties
    /// catch up. Match its window number at any layer. Skip the Window Server query entirely
    /// when there are no candidate full-screen windows on the main display.
    nonisolated static func hasVisibleFullScreen(in configuration: Record, visibleWindows: () -> [Record]) -> Bool {
        guard let spaces = mainSpaces(in: configuration) else { return false }
        let candidates = Set(spaces.compactMap { space -> Int? in
            guard space["type"] as? Int == 4, let id = space["fs_wid"] as? Int, id > 0 else { return nil }
            return id
        })
        guard !candidates.isEmpty else { return false }
        let windows = visibleWindows()
        guard windows.contains(where: { window in
            guard let id = window[kCGWindowNumber as String] as? Int else { return false }
            return candidates.contains(id)
        }) else { return false }

        // On exit, the same app window can remain onscreen with its old fs_wid.
        // The background unique to an ordinary desktop is a stronger signal.
        // Exclude normal app windows as they also carry stale memberships on entry.
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        let backgrounds = windows.compactMap { window -> Int? in
            guard let layer = window[kCGWindowLayer as String] as? Int, layer <= desktop else { return nil }
            return window[kCGWindowNumber as String] as? Int
        }
        return number(in: configuration, visibleIDs: Set(backgrounds)) == nil
    }

    static func currentDesktop() -> Int? {
        // Read-only hint, never a command to change macOS Spaces. If the preference format
        // changes, the caller can retain its layout and let the user select one manually.
        guard let configuration,
              let visible = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [Record]
        else { return nil }
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        let ids = visible.compactMap { window -> Int? in
            guard let level = window[kCGWindowLayer as String] as? Int,
                  level <= desktop || level == 0 else { return nil }
            return window[kCGWindowNumber as String] as? Int
        }
        return number(in: configuration, visibleIDs: Set(ids))
    }

    /// No screenshots, window titles or app names are needed. Shared windows such as the
    /// A-Worthy strip cannot identify a desktop. Full-screen apps do not consume a number.
    nonisolated static func number(in configuration: Record, visibleIDs: Set<Int>) -> Int? {
        guard let spaces = mainSpaces(in: configuration, allowSingleMonitor: true),
              let properties = configuration["Space Properties"] as? [Record] else { return nil }

        var memberships: [Int: Set<String>] = [:]
        for property in properties {
            guard let uuid = property["name"] as? String else { return nil }
            for id in property["windows"] as? [Int] ?? [] where visibleIDs.contains(id) {
                memberships[id, default: []].insert(uuid)
            }
        }
        let singletons = Set(memberships.values.compactMap { $0.count == 1 ? $0.first : nil })
        var names = Set<String>()
        var index = 0
        var active: Int?
        for space in spaces {
            guard let uuid = space["uuid"] as? String, names.insert(uuid).inserted,
                  let type = space["type"] as? Int else { return nil }
            if type == 0 { index += 1 }
            if singletons.contains(uuid) {
                guard active == nil, type == 0 else { return nil }
                active = index
            }
        }
        return active
    }
}
