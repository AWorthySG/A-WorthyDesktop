import AppKit
import ApplicationServices

/// One system-wide presentation observer for the two persistent desktop panels.
/// A regular maximised window can fill the usable frame, even with both auto-hide
/// preferences enabled. Neither the size of that window nor the Dock inset is a signal.
@MainActor
final class DesktopPanelVisibility: NSObject {
    nonisolated static var collectionBehavior: NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle]
    }

    /// Ordering a panel out during a Space transition can detach it from the
    /// other desktops. Keep its window registered, but remove its entire content
    /// and hit area from the presentation, even if a pointer fade is in progress.
    static func suspendForFullScreen(_ panel: NSPanel) {
        panel.ignoresMouseEvents = true
        panel.contentView?.isHidden = true
        panel.alphaValue = 0
        // Login or an upgrade can start in a full-screen app. Register the
        // invisible panel now, before the first ordinary desktop is visited.
        if !panel.isVisible {
            panel.collectionBehavior = collectionBehavior
            panel.orderFrontRegardless()
        }
    }

    /// Called on presentation changes and a Dock reveal, never on every pointer tick.
    static func showOnDesktop(_ panel: NSPanel) {
        let behaviour = collectionBehavior
        // AppKit can retain the requested flags after the system Dock restarts
        // while the window server has kept only a single desktop membership.
        if panel.isVisible && (!panel.isOnActiveSpace || DesktopSpaceObserver.hasPartialMembership(panel.windowNumber)) {
            panel.collectionBehavior.remove(.canJoinAllSpaces)
        }
        if panel.collectionBehavior != behaviour {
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
    private var windowCheck: Task<Void, Never>?
    private let focusedWindow = FullScreenWindowReader()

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
        workspace.addObserver(self, selector: #selector(applicationLaunched(_:)),
                              name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Read synchronously before either window is ordered onscreen, then recheck
        // in case the app launched partway through a Space transition.
        environmentChanged()
    }

    @objc private func applicationLaunched(_ notification: Notification) {
        // Enabling or disabling auto-hide can relaunch the system Dock and
        // rebuild the Spaces database even if the active desktop hasn't changed.
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == "com.apple.dock" { environmentChanged() }
    }

    @objc private func frontAppChanged() {
        // Focus can settle after the Space notification, including on entry.
        refresh()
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
            // Space membership updates can lag behind the animation.
            do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
            self?.refresh(reposition: true)
        }
    }

    enum Action: Equatable {
        case show, hide, checkFocus
    }

    // A newly created full-screen Space can be absent from the saved list for
    // the entire transition. An unknown desktop alone must never hide the UI.
    nonisolated static func action(systemFullScreen: Bool, canReadFocus: Bool,
                                   desktop: @autoclosure () -> Int?) -> Action {
        if systemFullScreen { return .hide }
        if canReadFocus && desktop() == nil { return .checkFocus }
        return .show
    }

    func repair() { refresh(reposition: true) }

    private func refresh(reposition: Bool = false) {
        windowCheck?.cancel()
        windowCheck = nil
        let systemFullScreen = Self.shouldHide(for: NSApplication.shared.currentSystemPresentationOptions)
            || DesktopSpaceObserver.hasVisibleFullScreen()
        let front = NSWorkspace.shared.frontmostApplication
        // Only use the focused window when there is no ambiguity about which
        // display it belongs to. Never prompt for Accessibility here.
        let canReadFocus = NSScreen.screens.count == 1 && front?.activationPolicy == .regular
            && front?.processIdentifier != ProcessInfo.processInfo.processIdentifier && AXIsProcessTrusted()
        switch Self.action(systemFullScreen: systemFullScreen, canReadFocus: canReadFocus,
                           desktop: DesktopSpaceObserver.currentDesktop()) {
        case .show: present(hidden: false, reposition: reposition)
        case .hide: present(hidden: true, reposition: reposition)
        case .checkFocus:
            guard let pid = front?.processIdentifier else { return }
            windowCheck = Task { [weak self, focusedWindow] in
                let fullScreen = await focusedWindow.isFullScreen(pid)
                guard !Task.isCancelled, let self,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.present(hidden: fullScreen, reposition: reposition)
            }
        }
    }

    private func present(hidden: Bool, reposition: Bool) {
        guard hidden != lastHidden || (reposition && !hidden) else { return }
        lastHidden = hidden
        apply(hidden)
    }
}

/// A slow app must never block the two desktop panels. Read only the focused
/// window's full-screen flag, never its title or contents.
private actor FullScreenWindowReader {
    func isFullScreen(_ pid: pid_t) -> Bool {
        guard !Task.isCancelled else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID(), !Task.isCancelled else { return false }
        let window = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.15)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value) == .success
            && (value as? Bool) == true
    }
}
