import AppKit
import ApplicationServices
import DesktopCore
import OSLog

private let placementLog = Logger(subsystem: "sg.aworthy.desktop", category: "WindowPlacement")

/// Global AppKit coordinates, including displays to the left or above the primary display.
struct LauncherWindowLayout: Equatable, Sendable {
    let display: CGRect
    let visible: CGRect
    let launcher: CGRect

    func frame(for window: CGRect, resizable: Bool) -> CGRect? {
        let top = min(visible.maxY, launcher.minY - 6)
        guard !window.isEmpty, display.contains(CGPoint(x: window.midX, y: window.midY)),
              window.maxX > launcher.minX, window.minX < launcher.maxX,
              window.maxY > top, top > visible.minY else { return nil }
        let height = min(window.height, top - visible.minY)
        guard resizable || height == window.height else { return nil }
        return CGRect(x: window.minX, y: top - height, width: window.width, height: height)
    }
}

/// Observe only the front app. Do not subscribe to move or resize events: once
/// a window has opened, the user can still drag or resize it freely.
@MainActor
final class LauncherWindowPlacement: NSObject {
    private var layout: LauncherWindowLayout?
    private var client: FrontWindowAccess?
    private var source: CFRunLoopSource?
    private var registration: Task<Void, Never>?
    private var pending: Task<Void, Never>?

    func update(_ next: LauncherWindowLayout?) {
        guard layout != next else { return }
        if next != nil { WindowProjectManager.shared.beginPlacement() }
        let workspace = NSWorkspace.shared.notificationCenter
        if layout == nil {
            for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
                workspace.addObserver(self, selector: #selector(frontChanged), name: name, object: nil)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(ownWindowOpened(_:)),
                                                   name: NSWindow.didBecomeMainNotification, object: nil)
        }
        layout = next
        if next == nil {
            workspace.removeObserver(self)
            NotificationCenter.default.removeObserver(self)
        }
        frontChanged()
    }

    private func disconnect() {
        pending?.cancel()
        registration?.cancel()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        client = nil
    }

    isolated deinit { disconnect() }

    @objc private func ownWindowOpened(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let layout,
              !(window is NSPanel), window.level == .normal, window.isOnActiveSpace,
              window.styleMask.contains(.titled), !window.styleMask.contains(.fullScreen),
              !window.isMiniaturized, window.isMovable, window.sheetParent == nil,
              WindowProjectManager.shared.permits(bundle: Bundle.main.bundleIdentifier, id: window.windowNumber),
              let target = layout.frame(for: window.frame, resizable: window.styleMask.contains(.resizable)),
              target.height >= window.minSize.height else { return }
        window.setFrame(target, display: true)
    }

    @objc private func frontChanged() {
        disconnect()
        guard layout != nil, let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !WindowProjectManager.shared.excluded(app.bundleIdentifier),
              DockBadgeReader.isAllowed else { return }
        let client = FrontWindowAccess(pid: app.processIdentifier) { [weak self] in self?.scheduleFit() }
        self.client = client
        scheduleFit()
        registration = Task { [weak self] in
            // Workspace can announce activation before the app accepts AX subscriptions.
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            let events = await client.observe()
            guard !Task.isCancelled, let self, self.client === client else { return }
            if let events {
                source = events.source
                CFRunLoopAddSource(CFRunLoopGetMain(), events.source, .commonModes)
            }
        }
    }

    private func scheduleFit() {
        pending?.cancel()
        guard let client, let layout else { return }
        pending = Task {
            // Opening and restoring windows can take several turns of the app's run loop.
            for delay in [120, 400] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let front = NSWorkspace.shared.frontmostApplication,
                      front.processIdentifier == client.pid, !front.isHidden,
                      !DesktopPanelVisibility.shouldHide(for: NSApp.currentSystemPresentationOptions),
                      let mainTop = NSScreen.screens.first?.frame.maxY else { return }
                if NSEvent.pressedMouseButtons == 0 {
                    await client.fitFocusedWindow(in: layout, mainTop: mainTop, bundle: front.bundleIdentifier)
                }
            }
        }
    }
}

/// A slow application's Accessibility calls must never stall the launcher or Dock.
actor FrontWindowAccess {
    let pid: pid_t
    private let app: AXUIElement
    private let changed: @MainActor @Sendable () -> Void
    private var observer: AXObserver?

    init(pid: pid_t, changed: @escaping @MainActor @Sendable () -> Void) {
        self.pid = pid
        self.changed = changed
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
    }

    // Only the run loop source crosses to the main actor for installation/removal.
    struct Events: @unchecked Sendable { let source: CFRunLoopSource }

    func observe() async -> Events? {
        var result: AXObserver?
        guard AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            // The owner removes the source on the main thread before releasing this client.
            let client = Unmanaged<FrontWindowAccess>.fromOpaque(context).takeUnretainedValue()
            placementLog.debug("Front window changed")
            MainActor.assumeIsolated { client.changed() }
        }, &result) == .success, let result else { return nil }
        observer = result
        var remaining = [kAXMainWindowChangedNotification, kAXFocusedWindowChangedNotification,
                         kAXWindowCreatedNotification, kAXWindowDeminiaturizedNotification]
        for delay in [0, 300, 650] {
            if remaining.isEmpty { break }
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            remaining = remaining.filter { event in
                guard !Task.isCancelled else { return false }
                let status = AXObserverAddNotification(result, app, event as CFString, Unmanaged.passUnretained(self).toOpaque())
                placementLog.debug("Window observer registration: \(event, privacy: .public), result \(status.rawValue)")
                return status == .cannotComplete || status == .failure
            }
        }
        return Events(source: AXObserverGetRunLoopSource(result))
    }

    func fitFocusedWindow(in layout: LauncherWindowLayout, mainTop: CGFloat, bundle: String?) async {
        guard !Task.isCancelled, let focused = value(app, kAXFocusedWindowAttribute) ?? value(app, kAXMainWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return }
        let window = focused as! AXUIElement
        guard let original = standardFrame(window, mainTop: mainTop),
              layout.display.contains(CGPoint(x: original.midX, y: original.midY)) else { return }
        let id = DesktopWindow.id(pid: pid, serverFrame: serverRect(original, mainTop: mainTop))
        let target = await MainActor.run { () -> CGRect? in
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  NSEvent.pressedMouseButtons == 0 else { return nil }
            return WindowProjectManager.shared.fit(window: original, bundle: bundle, id: id, layout: layout)
        }
        guard let target, !Task.isCancelled, frame(window, mainTop: mainTop)?.matches(original) == true else { return }
        _ = move(window, from: original, to: target, mainTop: mainTop)
    }

    /// Explicit commands only. Match the visible rectangle and refuse ambiguity
    /// (including duplicate tab groups) rather than moving a different window.
    func apply(_ candidate: DesktopWindow, target: CGRect, mainTop: CGFloat) -> Bool {
        guard !Task.isCancelled,
              let raw = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return false }
        var match: AXUIElement?
        for window in raw.prefix(40) {
            guard !Task.isCancelled else { return false }
            if standardFrame(window, mainTop: mainTop)?.matches(candidate.frame) == true {
                if match != nil { return false }
                match = window
            }
        }
        guard let match,
              DesktopWindow.id(pid: pid, serverFrame: serverRect(candidate.frame, mainTop: mainTop)) == candidate.id
              else { return false }
        return move(match, from: candidate.frame, to: target, mainTop: mainTop)
    }

    private func serverRect(_ rect: CGRect, mainTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainTop - rect.maxY, width: rect.width, height: rect.height)
    }

    private func standardFrame(_ window: AXUIElement, mainTop: CGFloat) -> CGRect? {
        AXUIElementSetMessagingTimeout(window, 0.15)
        guard value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              value(window, kAXMinimizedAttribute) as? Bool != true,
              value(window, kAXModalAttribute) as? Bool != true,
              value(window, "AXFullScreen") as? Bool != true else { return nil }
        return frame(window, mainTop: mainTop)
    }

    private func frame(_ window: AXUIElement, mainTop: CGFloat) -> CGRect? {
        var position = CGPoint.zero
        var size = CGSize.zero
        guard read(window, kAXPositionAttribute, .cgPoint, into: &position),
              read(window, kAXSizeAttribute, .cgSize, into: &size) else { return nil }
        return TopBarReveal.screenRect(fromWindowServer: CGRect(origin: position, size: size),
                                       mainDisplayHeight: mainTop)
    }

    private func move(_ window: AXUIElement, from original: CGRect, to target: CGRect, mainTop: CGFloat) -> Bool {
        if target.matches(original) { return true }
        let resize = target.size != original.size
        guard !Task.isCancelled, writable(window, kAXPositionAttribute) else { return false }
        if resize {
            guard writable(window, kAXSizeAttribute), !Task.isCancelled,
                  write(window, kAXSizeAttribute, .cgSize, target.size) else { return false }
            var actual = CGSize.zero
            guard read(window, kAXSizeAttribute, .cgSize, into: &actual),
                  abs(actual.height - target.height) <= 1, abs(actual.width - target.width) <= 1 else {
                _ = write(window, kAXSizeAttribute, .cgSize, original.size)
                return false
            }
        }
        let origin = serverRect(target, mainTop: mainTop).origin
        if Task.isCancelled || !write(window, kAXPositionAttribute, .cgPoint, origin) {
            if resize { _ = write(window, kAXSizeAttribute, .cgSize, original.size) }
            return false
        }
        return true
    }

    private func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func writable(_ window: AXUIElement, _ key: String) -> Bool {
        var flag: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(window, key as CFString, &flag) == .success && flag.boolValue
    }

    private func read<T>(_ window: AXUIElement, _ key: String, _ type: AXValueType, into output: inout T) -> Bool {
        guard let raw = value(window, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &output) { AXValueGetValue(raw as! AXValue, type, $0) }
    }

    private func write<T>(_ window: AXUIElement, _ key: String, _ type: AXValueType, _ input: T) -> Bool {
        guard let raw = withUnsafePointer(to: input, { AXValueCreate(type, $0) }) else { return false }
        return AXUIElementSetAttributeValue(window, key as CFString, raw) == .success
    }
}
