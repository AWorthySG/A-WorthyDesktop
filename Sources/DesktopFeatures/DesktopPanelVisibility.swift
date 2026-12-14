import AppKit

/// One system-wide presentation observer for the two persistent desktop panels.
/// A regular maximised window can fill the usable frame, even with both auto-hide
/// preferences enabled. Neither the size of that window nor the Dock inset is a signal.
@MainActor
final class DesktopPanelVisibility: NSObject {
    nonisolated static var collectionBehavior: NSWindow.CollectionBehavior {
        // Use the same Space policy as the watermark. Full-screen suppression is
        // handled separately below, without tying these panels to the manager.
        [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }

    /// Ordering a panel out during a Space transition can detach it from the
    /// other desktops. Keep its window registered, but remove its entire content
    /// and hit area from the presentation, even if a pointer fade is in progress.
    static func suspendForFullScreen(_ panel: NSPanel) {
        panel.ignoresMouseEvents = true
        panel.contentView?.isHidden = true
        panel.alphaValue = 0
    }

    /// Register after setting the level and frame. Repair a detached panel even
    /// if AppKit still reports canJoinAllSpaces. Do not undo a normal pointer fade.
    static func showOnDesktop(_ panel: NSPanel) {
        let behaviour = collectionBehavior
        if !panel.isVisible || !panel.isOnActiveSpace || panel.collectionBehavior != behaviour {
            if panel.collectionBehavior.contains(.canJoinAllSpaces) {
                panel.collectionBehavior.remove(.canJoinAllSpaces)
            }
            panel.collectionBehavior = behaviour
        }
        panel.orderFrontRegardless()
        if panel.contentView?.isHidden == true {
            panel.contentView?.isHidden = false
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
        }
    }

    nonisolated static func shouldHide(for options: NSApplication.PresentationOptions) -> Bool {
        options.contains(.fullScreen) || options.contains([.hideDock, .hideMenuBar])
    }

    private let apply: @MainActor (Bool) -> Void
    private var observation: NSKeyValueObservation?
    private var pending: Task<Void, Never>?
    private var lastHidden: Bool?

    init(apply: @escaping @MainActor (Bool) -> Void) {
        self.apply = apply
        super.init()
        observation = NSApplication.shared.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(environmentChanged), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(frontAppChanged),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Read synchronously before either window is ordered onscreen, then recheck
        // in case the app launched partway through a Space transition.
        environmentChanged()
    }

    @objc private func frontAppChanged() {
        // A full-screen app may close or be hidden as the Space settles.
        if lastHidden == true { refresh() }
    }

    @objc private func environmentChanged() {
        refresh(reposition: true)
        // Space and display notifications can precede the end of a transition.
        // Check during the animation and reposition once it settles.
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            self?.refresh(reposition: true)
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            self?.refresh(reposition: true)
            if self?.lastHidden == true {
                do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
                self?.refresh()
            }
        }
    }

    private func refresh(reposition: Bool = false) {
        let hidden = Self.shouldHide(for: NSApplication.shared.currentSystemPresentationOptions)
            || DesktopSpaceObserver.hasVisibleFullScreen()
        guard hidden != lastHidden || (reposition && !hidden) else { return }
        lastHidden = hidden
        apply(hidden)
    }
}
