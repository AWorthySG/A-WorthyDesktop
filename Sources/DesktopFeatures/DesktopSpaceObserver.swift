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

    static func currentDesktop() -> Int? {
        // Read-only hint, never a command to change macOS Spaces. If the preference format
        // changes, the caller can retain its layout and let the user select one manually.
        guard let configuration = CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString,
                                                             "com.apple.spaces" as CFString) as? Record,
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
        guard let management = configuration["Management Data"] as? Record,
              let monitors = management["Monitors"] as? [Record],
              let monitor = monitors.first(where: { $0["Display Identifier"] as? String == "Main" })
                ?? (monitors.count == 1 ? monitors.first : nil),
              let spaces = monitor["Spaces"] as? [Record],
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
