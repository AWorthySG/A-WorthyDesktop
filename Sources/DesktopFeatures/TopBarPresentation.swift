import AppKit
import Combine
import CoreText
import DesktopCore
import IOKit.ps
import Network
import SwiftUI

/// An off-screen render of the same controls as the desktop panel.
@MainActor
public struct AworthyTopBarSnapshot: View {
    public static var height: CGFloat { TopBarLayout.height }
    public static let preferredWidth: CGFloat = 1260

    private let palette: DesktopFeaturesPalette
    private let connectedViaWiFi: Bool?
    private let batteryPercent: Int?
    private let charging: Bool
    private let date: Date
    private let width: CGFloat

    public init(dark: Bool, connectedViaWiFi: Bool?, batteryPercent: Int?, charging: Bool = false,
                date: Date = Date(), width: CGFloat = Self.preferredWidth) {
        palette = .standard(dark: dark)
        self.connectedViaWiFi = connectedViaWiFi
        self.batteryPercent = batteryPercent
        self.charging = charging
        self.date = date
        self.width = width
    }

    public var body: some View {
        TopBarContent(palette: palette, connectedViaWiFi: connectedViaWiFi, batteryPercent: batteryPercent,
                      charging: charging, date: date, openManager: {}, openLauncher: {})
            .frame(width: width, height: Self.height)
    }
}

@MainActor
final class TopBarPresentation: NSObject {
    private var panel: NSPanel?
    private var host: TopBarHostingView?
    private var status: TopBarStatus?
    private var displayID: CGDirectDisplayID?
    private var revealTimer: Timer?
    private var steppedAside = false
    private var hiddenForFullScreen = false
    private let windowPlacement = LauncherWindowPlacement()
    private let desktopPhoto: LauncherPhoto?
    private let renewal: InboxRenewalIndicator?
    private var fitWindows = false
    /// Control-Option-1 and on, one per app button. Identifiers from 10 keep clear of the launcher (1)
    /// and teaching (2) shortcuts.
    private var appHotkeys: [GlobalHotkey] = []

    init(settingsDirectory: URL?, renewal: InboxRenewalIndicator?) {
        self.renewal = renewal
        desktopPhoto = LauncherPhoto(directory: settingsDirectory)
        super.init()
    }

    private func registerAppHotkeys() {
        guard appHotkeys.isEmpty else { return }
        for index in 0..<StripPins.count {
            guard let keyCode = QuickAppShortcut.keyCode(at: index), let label = QuickAppShortcut.label(at: index) else { break }
            let hotkey = GlobalHotkey(identifier: UInt32(10 + index))
            // A combination another app already holds is skipped; the button still works.
            try? hotkey.register(keyCode: keyCode, modifiers: QuickAppShortcut.modifiers, label: label) { [weak self] in
                // Resolve the *current* slot at invocation. A desktop change or
                // a drag never needs to unregister and re-register hot keys.
                guard let bar = self?.host?.rootView else { return }
                let style = SmartLauncherPreferences.shared
                let layout = style.layout(desktop: bar.status.desktop)
                StripApplications.open(style.row(layout)[index], inbox: bar.inbox, classFiles: bar.classFiles)
            }
            appHotkeys.append(hotkey)
        }
    }

    func show(palette: DesktopFeaturesPalette, fitWindows: Bool, agenda: AgendaProvider?, brandMark: NSImage? = nil,
              lessons: LessonActions? = nil, workspace: WorkspacePreferences? = nil,
              inbox: @escaping () -> Void = {}, classFiles: @escaping () -> Void = {},
              openManager: @escaping () -> Void, openLauncher: @escaping () -> Void) {
        self.fitWindows = fitWindows
        if panel == nil {
            if let screen = NSScreen.main ?? NSScreen.screens.first { displayID = Self.id(of: screen) }
            let status = TopBarStatus()
            status.track(workspace)
            let host = TopBarHostingView(rootView: LiveTopBar(
                palette: palette, status: status, agenda: agenda, brandMark: brandMark, lessons: lessons, workspace: workspace, renewal: renewal, inbox: inbox, classFiles: classFiles,
                openManager: openManager, openLauncher: openLauncher
            ))
            let panel = TopBarPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
            panel.contentView = host
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.isMovable = false
            panel.isExcludedFromWindowsMenu = true
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            // Above regular app windows and below the launcher and floating palettes.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
            panel.collectionBehavior = DesktopPanelVisibility.collectionBehavior
            self.status = status
            self.host = host
            self.panel = panel
            setHiddenForFullScreen(hiddenForFullScreen)
            registerAppHotkeys()
        } else if let status {
            // Keep the observers and panel while theme colors change.
            status.track(workspace)
            host?.rootView = LiveTopBar(palette: palette, status: status, agenda: agenda, brandMark: brandMark,
                                        lessons: lessons, workspace: workspace, renewal: renewal, inbox: inbox, classFiles: classFiles, openManager: openManager, openLauncher: openLauncher)
            reposition()
        }
    }

    func setHiddenForFullScreen(_ hidden: Bool) {
        hiddenForFullScreen = hidden
        guard let panel else { return }
        if hidden {
            desktopPhoto?.update(nil)
            WindowProjectManager.shared.setLauncher(nil)
            windowPlacement.update(nil)
            revealTimer?.invalidate()
            revealTimer = nil
            DesktopPanelVisibility.suspendForFullScreen(panel)
            status?.stop()
            return
        }
        // A fade in progress when the Space changed must not leave an invisible bar.
        if revealTimer == nil {
            steppedAside = false
            revealTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPointer() }
            }
        }
        reposition()
    }

    /// The picture can differ from one desktop to the next. Check that the framed photo still belongs on it.
    func refreshDesktopPhoto() {
        guard !hiddenForFullScreen, let panel else { return }
        desktopPhoto?.update(panel)
    }

    func hide() {
        desktopPhoto?.update(nil)
        WindowProjectManager.shared.setLauncher(nil)
        windowPlacement.update(nil)
        guard let panel else { return }
        status?.stop()
        status?.stopTracking()
        appHotkeys.forEach { $0.unregister() }
        appHotkeys = []
        revealTimer?.invalidate()
        revealTimer = nil
        steppedAside = false
        panel.close()
        self.panel = nil
        host = nil
        status = nil
        displayID = nil
    }

    private func reposition() {
        guard !hiddenForFullScreen, let panel else { return }
        defer {
            updateWindowPlacement()
            desktopPhoto?.update(panel)
        }
        let screen = NSScreen.screens.first { Self.id(of: $0) == displayID } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else {
            panel.orderOut(nil)
            status?.stop()
            return
        }
        displayID = Self.id(of: screen)
        let menuBarHides = UserDefaults.standard.bool(forKey: "_HIHideMenuBar")
        if case .split(let strip, let gap) = TopBarLayout.placement(
            screen: screen.frame, leftOfNotch: screen.auxiliaryTopLeftArea, rightOfNotch: screen.auxiliaryTopRightArea,
            menuBarHides: menuBarHides) {
            // Split like the menu bar, just below its strip, so the menu bar slides down above it.
            let range = CGFloat(gap.lowerBound)...CGFloat(gap.upperBound)
            if status?.split != range { status?.split = range }
            panel.setFrame(strip, display: true)
        } else {
            if status?.split != nil { status?.split = nil }
            let visible = screen.visibleFrame
            let height = AworthyTopBarSnapshot.height
            let width = min(AworthyTopBarSnapshot.preferredWidth, visible.width - 28)
            let safeTop = min(visible.maxY, screen.frame.maxY - max(28, screen.safeAreaInsets.top))
            guard width >= 282, safeTop - visible.minY >= height + 7 else {
                panel.orderOut(nil)
                status?.stop()
                return
            }
            panel.setFrame(NSRect(x: visible.midX - width / 2, y: safeTop - height - 7,
                                  width: width, height: height), display: true)
        }
        DesktopPanelVisibility.showOnDesktop(panel)
        status?.start()
    }

    private func updateWindowPlacement() {
        WindowProjectManager.shared.setLauncher(hiddenForFullScreen || panel?.isVisible != true ? nil : panel?.frame)
        guard fitWindows, !hiddenForFullScreen, let panel, panel.isVisible, let screen = panel.screen else {
            windowPlacement.update(nil)
            return
        }
        windowPlacement.update(LauncherWindowLayout(display: screen.frame, visible: screen.visibleFrame,
                                                    launcher: panel.frame))
    }

    /// Fades the bar out and lets clicks through while the pointer is near it over an app window.
    private func followPointer() {
        guard !hiddenForFullScreen, let panel, panel.isVisible else { return }
        let pointer = NSEvent.mouseLocation
        // Look for windows only when the pointer is close, so the check costs nothing the rest of the time.
        let near = panel.frame.insetBy(dx: -TopBarReveal.margin, dy: -TopBarReveal.margin).contains(pointer)
        let aside = near && TopBarReveal.stepsAside(pointer: pointer, bar: panel.frame,
                                                    windowBeneath: Self.appWindowBeneath(panel.frame, at: pointer))
        guard aside != steppedAside else { return }
        steppedAside = aside
        panel.ignoresMouseEvents = aside
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = aside ? 0 : 1
        }
    }

    /// A window under the clock should not hide the app buttons on the other side.
    private static func appWindowBeneath(_ bar: NSRect, at pointer: CGPoint) -> Bool {
        guard let mainHeight = NSScreen.screens.first?.frame.height,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return windows.contains { info in
            guard info[kCGWindowLayer as String] as? Int == 0,
                  info[kCGWindowOwnerPID as String] as? Int32 != ownPID,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            let window = TopBarReveal.screenRect(fromWindowServer: rect, mainDisplayHeight: mainHeight)
            return TopBarReveal.overlaps(pointer: pointer, bar: bar, window: window)
        }
    }

    private static func id(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// A borderless panel cannot become key by default, and a popover from a non-key window closes
/// at once. As a non-activating panel it takes key focus without bringing the app forward.
private final class TopBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // AppKit pushes windows below the menu bar area; the bar belongs in the strip beside the camera.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
private final class TopBarHostingView: NSHostingView<LiveTopBar> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class TopBarStatus: ObservableObject {
    /// The clear gap around the camera while the bar sits split in the top strip; nil below the menu bar.
    @Published var split: ClosedRange<CGFloat>?
    @Published private(set) var connectedViaWiFi: Bool?
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var charging = false
    private var monitor: NWPathMonitor?
    private var batteryTimer: Timer?
    private var generation = UUID()
    @Published private(set) var desktop: Int?
    private weak var bound: WorkspacePreferences?
    private var updates: AnyCancellable?
    private var fallback: DesktopSpaceObserver?

    /// Reuse the Dock's event-driven desktop observer. If the Dock is disabled,
    /// keep the launcher independent, with its own observer and no polling.
    func track(_ workspace: WorkspacePreferences?) {
        if workspace === bound, updates != nil || fallback != nil { return }
        stopTracking()
        if let workspace {
            bound = workspace
            updates = workspace.$desktop.removeDuplicates().sink { [weak self] number in
                if let number { self?.desktop = number }
            }
        } else {
            let observer = DesktopSpaceObserver()
            observer.start { [weak self] number in
                if let number { self?.desktop = number }
            }
            fallback = observer
        }
    }

    func stopTracking() {
        updates = nil
        bound = nil
        fallback?.stop()
        fallback = nil
    }

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        let generation = self.generation
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied && path.usesInterfaceType(.wifi)
            Task { @MainActor in
                guard self?.generation == generation else { return }
                self?.connectedViaWiFi = connected
            }
        }
        monitor.start(queue: DispatchQueue(label: "A-Worthy Desktop top bar Wi-Fi"))
        self.monitor = monitor
        refreshBattery()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshBattery() }
        }
    }

    func stop() {
        generation = UUID()
        monitor?.cancel()
        monitor = nil
        batteryTimer?.invalidate()
        batteryTimer = nil
        connectedViaWiFi = nil
    }

    private func refreshBattery() {
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                      info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let current = info[kIOPSCurrentCapacityKey] as? Double,
                      let maximum = info[kIOPSMaxCapacityKey] as? Double,
                      maximum > 0, maximum.isFinite, current.isFinite else { continue }
                batteryPercent = Int(min(100, max(0, (current / maximum * 100).rounded())))
                charging = info[kIOPSIsChargingKey] as? Bool ?? false
                return
            }
        }
        batteryPercent = nil
        charging = false
    }
}

@MainActor
private struct LiveTopBar: View {
    let palette: DesktopFeaturesPalette
    @ObservedObject var status: TopBarStatus
    let agenda: AgendaProvider?
    let brandMark: NSImage?
    let lessons: LessonActions?
    let workspace: WorkspacePreferences?
    let renewal: InboxRenewalIndicator?
    let inbox: () -> Void
    let classFiles: () -> Void
    let openManager: () -> Void
    let openLauncher: () -> Void

    var body: some View {
        if let agenda {
            AgendaTopBar(agenda: agenda, bar: self)
        } else {
            content(agenda: nil)
        }
    }

    func content(agenda snapshot: AgendaSnapshot?) -> some View {
        TimelineView(.everyMinute) { entry in
            TopBarContent(palette: palette, connectedViaWiFi: status.connectedViaWiFi,
                          batteryPercent: status.batteryPercent, charging: status.charging,
                          date: entry.date, openManager: openManager, openLauncher: openLauncher,
                          agenda: snapshot, brandMark: brandMark, lessons: lessons, split: status.split, workspace: workspace, renewal: renewal,
                          inbox: inbox, classFiles: classFiles, desktop: status.desktop)
        }
    }
}

/// Redraws the top bar when today's agenda changes.
@MainActor
private struct AgendaTopBar: View {
    @ObservedObject var agenda: AgendaProvider
    let bar: LiveTopBar

    var body: some View { bar.content(agenda: agenda.snapshot) }
}

@MainActor
private struct TopBarContent: View {
    let palette: DesktopFeaturesPalette
    let connectedViaWiFi: Bool?
    let batteryPercent: Int?
    let charging: Bool
    let date: Date
    let openManager: () -> Void
    let openLauncher: () -> Void
    var agenda: AgendaSnapshot? = nil
    /// Use the bundled Education mark until an active theme provides its own.
    var brandMark: NSImage? = nil
    var lessons: LessonActions? = nil
    /// The clear area between the two groups on a display with a camera.
    var split: ClosedRange<CGFloat>? = nil
    var workspace: WorkspacePreferences? = nil
    var renewal: InboxRenewalIndicator? = nil
    var inbox: () -> Void = {}
    var classFiles: () -> Void = {}
    var desktop: Int?
    @ObservedObject var style = SmartLauncherPreferences.shared
    @ObservedObject var privacy = DesktopPrivacy.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var layout: DockWorkspace { style.layout(desktop: desktop) }
    private var shortcuts: [String] { style.row(layout) }
    private var animated: Bool { style.animations && !reduceMotion }

    private var ink: Color { Color(nsColor: palette.foreground) }
    private var paper: Color { Color(nsColor: palette.surface) }
    private var muted: Color { ink.opacity(0.69) }
    private var wifiInk: Color {
        guard connectedViaWiFi == true else { return muted }
        return palette.dark ? Color(red: 0.63, green: 0.86, blue: 0.71) : Color(red: 0.10, green: 0.41, blue: 0.25)
    }
    private var wifiLabel: String {
        switch connectedViaWiFi {
        case true?: "Wi-Fi is the active network route"
        case false?: "Wi-Fi is not the active network route"
        case nil: "Wi-Fi route status unavailable"
        }
    }

    var body: some View {
        Group {
            if let split { splitBody(gap: split) } else { fullBody }
        }
        .foregroundStyle(ink)
        .colorScheme(palette.dark ? .dark : .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("A-Worthy top bar")
        .animation(animated ? .easeInOut(duration: 0.18) : nil, value: shortcuts)
    }

    private var fullBody: some View {
        ViewThatFits(in: .horizontal) {
            if !style.compact { row(compact: false) }
            row(compact: true)
            row(compact: true, groupApps: true)
            ScrollView(.horizontal) { row(compact: true, groupApps: true) }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { casing(radius: 16, shadow: CGSize(width: 2, height: 3)) }
        .padding(.horizontal, 3)
        .padding(.vertical, style.compact ? 7 : 3)
    }

    private func row(compact: Bool, groupApps: Bool = false) -> some View {
        HStack(spacing: 8) {
            leftItems(compact: compact, groupApps: groupApps)
            Spacer(minLength: 0)
            rightItems(compact: compact)
        }
    }

    /// Keep the launch actions together on the left and the workspace and
    /// system status on the right. Shorten labels before reducing visibility.
    private func splitBody(gap: ClosedRange<CGFloat>) -> some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                half(spacing: 5) { leftItems(compact: $0 == .icons, logoOnly: $0 != .full) }
                    .padding(.leading, 14)
                    .frame(width: max(0, gap.lowerBound), alignment: .leading)
                Color.clear.frame(width: max(0, gap.upperBound - gap.lowerBound))
                half { rightItems(compact: $0 == .icons, stacked: $0 != .full) }
                    .padding(.trailing, 14)
                    .frame(width: max(0, proxy.size.width - gap.upperBound), alignment: .trailing)
            }
            .frame(height: proxy.size.height, alignment: .center)
        }
    }

    private enum Detail { case full, condensed, icons }

    private func half<Content: View>(spacing: CGFloat = 8, @ViewBuilder content: (Detail) -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            if !style.compact {
                HStack(spacing: spacing) { content(.full) }.fixedSize(horizontal: true, vertical: false)
                HStack(spacing: min(spacing, 7)) { content(.condensed) }.fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: min(spacing, 7)) { content(.icons) }.fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal) {
                HStack(spacing: 7) { content(.icons) }
            }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 9)
        .frame(height: TopBarLayout.height - (style.compact ? 14 : 4))
        .background { casing(radius: 16, shadow: CGSize(width: 1, height: 1.5)) }
    }

    private func casing(radius: CGFloat, shadow: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return ZStack {
            shape.fill(palette.shadow).offset(shadow)
            shape.fill(paper)
            if style.gradients {
                shape.fill(style.gradient(for: .automatic(desktop: desktop), date: date, dark: palette.dark))
            }
            shape.strokeBorder(palette.outline, lineWidth: split == nil ? 2 : 1.5)
        }
    }

    @ViewBuilder
    private func leftItems(compact: Bool, logoOnly: Bool = false, groupApps: Bool = false) -> some View {
        brand(compact: logoOnly || compact)
        if split == nil && !logoOnly && !compact { rule }
        action(.search, title: "Launcher", compact: compact, invoke: openLauncher)
            .contextMenu {
                if !privacy.policy.active {
                    ForEach(QuickTool.allCases) { tool in
                        Button(tool.rawValue, systemImage: tool.symbol) {
                            QuickTool.request = tool
                            openLauncher()
                        }
                    }
                }
            }
        if groupApps {
            Menu {
                ForEach(shortcuts, id: \.self) { pin in
                    Button(StripPins.title(pin)) { StripApplications.open(pin, inbox: inbox, classFiles: classFiles) }
                }
            } label: {
                Label("Apps", systemImage: "square.grid.2x2.fill")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        } else {
            ForEach(Array(shortcuts.enumerated()), id: \.element) { index, pin in
                quickAppButton(pin, index: index)
            }
        }
        if let agenda, let lessons, let lesson = agenda.joinableEvent(at: date), let link = lesson.joinURL {
            joinButton(lesson, link: link, compact: compact, open: lessons.open)
        }
    }

    @ViewBuilder
    private func rightItems(compact: Bool, stacked: Bool = false) -> some View {
        if let workspace {
            WorkspaceSwitcher(settings: workspace, compact: compact, inbox: inbox, topBar: true)
        }
        if privacy.policy.active {
            Button(action: DesktopPrivacy.toggle) {
                chip(tint: wifiInk, square: true) {
                    Image(systemName: "eye.slash.fill").font(.system(size: 20, weight: .bold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Classroom privacy on")
            .help("Turn off classroom privacy")
        } else if let renewal { InboxRenewalButton(indicator: renewal, palette: palette) }
        statusChip(.wifi, title: "Wi-Fi", color: wifiInk, compact: true)
            .accessibilityLabel(wifiLabel)
        if let batteryPercent {
            statusChip(charging ? .charging : .battery, title: "\(batteryPercent)%",
                       color: charging ? wifiInk : ink, compact: false)
                .accessibilityLabel(charging ? "Battery \(batteryPercent) percent, charging"
                                    : "Battery \(batteryPercent) percent")
        }
        chip {
            Text(TopBarClock.text(for: date, compact: compact, stacked: stacked))
                .font(TopBarTypography.font(style.captionSize, weight: 850))
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Date and time")
        .accessibilityValue(TopBarClock.spokenText(for: date))
        action(.settings, title: "Settings", compact: true) { SettingsMenu.show(openManager: openManager) }
    }

    private func joinButton(_ lesson: AgendaEvent, link: URL, compact: Bool, open: @escaping (URL) -> Void) -> some View {
        Button { open(link) } label: {
            HStack(spacing: 5) {
                Image(systemName: "video.fill").font(.system(size: 18, weight: .bold))
                if !compact { Text("Join").font(TopBarTypography.font(style.captionSize, weight: 900)) }
            }
            .foregroundStyle(paper)
            .padding(.horizontal, 10)
            .frame(minWidth: TopBarLayout.buttonSide, minHeight: TopBarLayout.buttonSide)
            .background(palette.focus, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(privacy.policy.active ? "Join lesson" : "Join " + lesson.title)
        .help(privacy.policy.active ? "Open the lesson link" : "Open the lesson link for " + lesson.title)
    }

    /// Give the sticker most of the button face, keeping the whole square clickable.
    private func quickAppButton(_ pin: String, index: Int) -> some View {
        let title = StripPins.title(pin)
        let shortcut = QuickAppShortcut.label(at: index)
        return Button { StripApplications.open(pin, inbox: inbox, classFiles: classFiles) } label: {
            chip(square: true, side: style.iconSide) {
                StripSticker(pin: pin, side: style.iconSide)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open " + title)
        .help("Open " + title + (shortcut.map { " (\($0))" } ?? ""))
        .modifier(StripPinEditing(style: style, layout: layout, index: index))
    }

    /// Every button and status in the bar shares one sticker-chip look: paper, ink outline and a
    /// small offset shadow, echoing the bar's own casing.
    private func chip<Content: View>(tint: Color? = nil, square: Bool = false,
                                     side: CGFloat = TopBarLayout.buttonSide,
                                     @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return content()
            .padding(.horizontal, square ? 0 : 9)
            .frame(width: square ? side : nil, height: side)
            .background {
                shape.fill(palette.shadow).offset(x: 1.5, y: 2)
                shape.fill(tint.map { $0.opacity(palette.dark ? 0.26 : 0.14) } ?? Color.clear).background(shape.fill(paper))
                shape.strokeBorder(palette.outline.opacity(palette.dark ? 0.75 : 0.85), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
    }

    private var rule: some View {
        Rectangle().fill(palette.outline.opacity(0.5))
            .frame(width: 1, height: 30)
            .accessibilityHidden(true)
    }

    private func brand(compact: Bool) -> some View {
        HStack(spacing: 7) {
            Image(nsImage: brandMark ?? EducationMark.bundled)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .foregroundStyle(ink)
                .frame(width: 23, height: 36)
                .accessibilityHidden(true)
            if !compact {
                Text("A-Worthy")
                    .font(TopBarTypography.font(style.captionSize + 3, weight: 950))
                    .fixedSize()
            }
        }
        .accessibilityLabel("A-Worthy")
    }

    private func action(_ icon: TopBarGlyph.Kind, title: String, compact: Bool, invoke: @escaping () -> Void) -> some View {
        Button(action: invoke) {
            chip(tint: compact ? nil : palette.focus, square: compact,
                 side: icon == .search ? style.iconSide : TopBarLayout.buttonSide) {
                HStack(spacing: 6) {
                    symbol(icon, color: palette.focus)
                    if !compact {
                        Text(title).font(TopBarTypography.font(style.captionSize, weight: 850)).fixedSize()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private func statusChip(_ icon: TopBarGlyph.Kind, title: String, color: Color, compact: Bool) -> some View {
        chip(square: compact) {
            HStack(spacing: 5) {
                symbol(icon, color: color)
                if !compact {
                    Text(title)
                        .font(TopBarTypography.font(style.captionSize, weight: 850))
                        .monospacedDigit()
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
    }

    @ViewBuilder
    private func symbol(_ kind: TopBarGlyph.Kind, color: Color) -> some View {
        let level = Double(batteryPercent ?? 0) / 100
        switch kind {
        case .search: AWorthyIcon(kind: .search, dark: palette.dark).frame(width: 34, height: 34)
        case .settings: AWorthyIcon(kind: .settings, dark: palette.dark).frame(width: 34, height: 34)
        case .wifi:
            AWorthyIcon(kind: .wifi(connected: connectedViaWiFi == true), dark: palette.dark).frame(width: 34, height: 34)
        case .battery, .charging:
            AWorthyIcon(kind: .battery(level: level, charging: kind == .charging), dark: palette.dark)
                .frame(width: 36, height: 36)
        default:
            TopBarGlyph(kind)
                .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
        }
    }
}

@MainActor
enum TopBarTypography {
    private static let base: CTFont? = {
        if let url = Bundle.main.url(forResource: "Nunito", withExtension: "ttf"),
           let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
           let descriptor = descriptors.first {
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return CTFontCreateWithFontDescriptor(descriptor, 14, nil)
        }
        for name in ["Nunito", "Nunito-Regular"] {
            if let font = NSFont(name: name, size: 14) { return font as CTFont }
        }
        return nil
    }()

    static func font(_ size: CGFloat, weight: Int) -> Font {
        guard base != nil else { return .system(size: size * DesktopReadability.factor, weight: .bold, design: .rounded) }
        return Font(native(size, weight: weight))
    }

    static func native(_ size: CGFloat, weight: Int) -> NSFont {
        let size = size * DesktopReadability.factor
        guard let base else { return .boldSystemFont(ofSize: size) }
        let variation = [NSNumber(value: 0x77676874): NSNumber(value: weight)]
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: variation] as CFDictionary)
        return CTFontCreateCopyWithAttributes(base, size, nil, descriptor) as NSFont
    }
}

private struct TopBarGlyph: Shape {
    enum Kind { case search, wifi, battery, charging, settings, calendar }
    let kind: Kind

    init(_ kind: Kind) { self.kind = kind }

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            let origin = point(x, y), far = point(x + w, y + h)
            return CGRect(origin: origin, size: CGSize(width: far.x - origin.x, height: far.y - origin.y))
        }
        var path = Path()
        switch kind {
        case .search:
            path.addEllipse(in: box(4, 4, 12, 12))
            path.move(to: point(14.5, 14.5)); path.addLine(to: point(20, 20))
        case .wifi:
            path.move(to: point(3, 8)); path.addQuadCurve(to: point(21, 8), control: point(12, 0.8))
            path.move(to: point(6, 12)); path.addQuadCurve(to: point(18, 12), control: point(12, 7))
            path.move(to: point(9.2, 16)); path.addQuadCurve(to: point(14.8, 16), control: point(12, 13.5))
            path.addEllipse(in: box(11.4, 19, 1.2, 1.2))
        case .battery, .charging:
            path.addRoundedRect(in: box(2, 6, 17, 12), cornerSize: CGSize(width: 2, height: 2))
            path.move(to: point(22, 10)); path.addLine(to: point(22, 14))
            if kind == .charging {
                path.move(to: point(12, 8)); path.addLine(to: point(9, 12.3))
                path.addLine(to: point(12, 12.3)); path.addLine(to: point(10, 16))
            } else {
                path.move(to: point(6, 12)); path.addLine(to: point(14, 12))
            }
        case .settings:
            for index in 0..<24 {
                let angle = CGFloat(index) * .pi / 12
                let radius: CGFloat = index.isMultiple(of: 3) ? 7.2 : 9.3
                let position = point(12 + radius * cos(angle), 12 + radius * sin(angle))
                if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
            }
            path.closeSubpath()
            path.addEllipse(in: box(9.5, 9.5, 5, 5))
        case .calendar:
            path.addRoundedRect(in: box(3.5, 5, 17, 15), cornerSize: CGSize(width: 2.5, height: 2.5))
            path.move(to: point(3.5, 10)); path.addLine(to: point(20.5, 10))
            path.move(to: point(8, 3)); path.addLine(to: point(8, 7))
            path.move(to: point(16, 3)); path.addLine(to: point(16, 7))
        }
        return path
    }
}

/// Today's timed events and the reminders due today, shown from the top bar and the menu bar panel.
@MainActor
struct TodayList: View {
    let agenda: AgendaSnapshot
    let date: Date
    let palette: DesktopFeaturesPalette
    /// Padding and width for the popover. The menu bar panel passes 0 and `nil` to fit its own layout.
    var inset: CGFloat = 16
    var width: CGFloat? = 290
    /// Adds Join and lesson folder buttons to events. The widget leaves it out.
    var actions: LessonActions? = nil

    var body: some View {
        let events = agenda.events.filter { !$0.allDay && $0.end > date }.sorted { $0.start < $1.start }
        let allDay = agenda.events.filter(\.allDay)
        let tasks = agenda.todayTasks(at: date)
        VStack(alignment: .leading, spacing: 10) {
            Text("Today")
                .font(TopBarTypography.font(17, weight: 950))
                .accessibilityAddTraits(.isHeader)
            if events.isEmpty && allDay.isEmpty && tasks.isEmpty {
                Text("No more events or reminders today.")
                    .font(TopBarTypography.font(13, weight: 650))
                    .foregroundStyle(Color(nsColor: palette.foreground).opacity(0.69))
            }
            ForEach(Array(allDay.enumerated()), id: \.offset) { _, event in
                row(title: event.title, detail: "All day")
            }
            ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                VStack(alignment: .leading, spacing: 4) {
                    row(title: event.title, detail: event.start <= date ? "Now, until " + event.end.formatted(date: .omitted, time: .shortened)
                        : event.start.formatted(date: .omitted, time: .shortened))
                    if let actions { lessonButtons(event, actions: actions) }
                }
            }
            if !tasks.isEmpty {
                Divider()
                Text("Reminders").font(TopBarTypography.font(13, weight: 900))
                ForEach(Array(tasks.enumerated()), id: \.offset) { _, task in
                    row(title: task.title, detail: task.due.map { due in
                        if due < Calendar.current.startOfDay(for: date) { return "Overdue" }
                        return task.allDay == true ? "Today" : due.formatted(date: .omitted, time: .shortened)
                    } ?? "No due date")
                }
            }
        }
        .padding(inset)
        .frame(width: width, alignment: .leading)
        .foregroundStyle(Color(nsColor: palette.foreground))
        .background(Color(nsColor: palette.surface))
        .colorScheme(palette.dark ? .dark : .light)
    }

    @ViewBuilder
    private func lessonButtons(_ event: AgendaEvent, actions: LessonActions) -> some View {
        let folder = actions.folder(event)
        if event.joinURL != nil || folder != nil {
            HStack(spacing: 6) {
                if let link = event.joinURL {
                    Button("Join", systemImage: "video.fill") { actions.open(link) }
                        .help("Open the lesson link")
                }
                if let folder {
                    Button(folder.lastPathComponent, systemImage: "folder.fill") { actions.open(folder) }
                        .help("Open the folder for this lesson")
                }
            }
            .buttonStyle(.borderless)
            .font(TopBarTypography.font(12, weight: 800))
            .foregroundStyle(palette.focus)
        }
    }

    private func row(title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(TopBarTypography.font(13, weight: 800)).lineLimit(2)
            Spacer(minLength: 8)
            Text(detail)
                .font(TopBarTypography.font(12, weight: 700))
                .foregroundStyle(palette.focus)
                .monospacedDigit()
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the Today list and top bar can do with a lesson: find its folder and open a link or folder.
struct LessonActions {
    var folder: (AgendaEvent) -> URL?
    var open: (URL) -> Void
}

/// Apps and sites with a one-click button in the top bar: chat apps, then the A-Worthy apps.
/// Apps not installed on this Mac are left out.
@MainActor
enum QuickApps {
    struct App: Identifiable {
        let name: String
        let url: URL
        let icon: NSImage
        let isWebsite: Bool
        var id: String { name }
    }

    enum Target {
        /// Bundle identifiers, preferred first, then app names to look for in the Chrome Apps folder.
        /// With a fallback address, a website opens when the app is not installed.
        case application(bundleIDs: [String], chromeAppNames: [String] = [], fallback: String? = nil)
        case website(String)
    }

    static let catalogue: [(name: String, target: Target)] = [
        ("Telegram", .application(bundleIDs: ["ru.keepcoder.Telegram", "com.tdesktop.Telegram", "org.telegram.desktop"])),
        ("WhatsApp", .application(bundleIDs: ["net.whatsapp.WhatsApp", "desktop.WhatsApp"])),
        ("Whiteboard", .application(bundleIDs: ["com.google.Chrome.app.bjegdhmhbocbmieaadifinpcfmapepil"],
                                    chromeAppNames: ["A Worthy Whiteboard", "A-Worthy Whiteboard"])),
        ("LMS", .application(bundleIDs: ["com.google.Chrome.app.glehcgipolpjgbnbphkpddlooebplenl"],
                             chromeAppNames: ["A Worthy Learning Platform"], fallback: "https://lms.a-worthy.com")),
        ("Adventure", .application(bundleIDs: [AdventureWebApp.chromeID], chromeAppNames: [AdventureWebApp.name])),
        ("Lure Master", .application(bundleIDs: ["com.google.Chrome.app.jphfepaklgbnlpandijbcmcmpbleiann"],
                                     chromeAppNames: ["A-Worthy's Lure Master"])),
    ]

    /// Looked up once per launch; an app installed later appears after the next restart.
    static let installed: [App] = catalogue.compactMap { resolve($0.name, $0.target) }

    static func resolve(_ name: String, _ target: Target,
                        applicationsFolder: URL = URL.homeDirectory.appending(path: "Applications"))
        -> App? {
        func website(_ address: String) -> App? {
            guard let url = URL(string: address) else { return nil }
            let icon = NSImage(systemSymbolName: "graduationcap.fill", accessibilityDescription: nil) ?? NSImage()
            return App(name: name, url: url, icon: icon, isWebsite: true)
        }
        switch target {
        case .website(let address):
            return website(address)
        case .application(let bundleIDs, let chromeAppNames, let fallback):
            if let url = applicationURL(bundleIDs: bundleIDs, chromeAppNames: chromeAppNames,
                                        applicationsFolder: applicationsFolder) {
                return App(name: name, url: url, icon: NSWorkspace.shared.icon(forFile: url.path), isWebsite: false)
            }
            return fallback.flatMap(website)
        }
    }

    static func applicationURL(bundleIDs: [String], chromeAppNames: [String],
                               applicationsFolder: URL = URL.homeDirectory.appending(path: "Applications"))
        -> URL? {
        if bundleIDs.contains(AdventureWebApp.chromeID), let safari = AdventureWebApp.safariURL(in: applicationsFolder) {
            return safari
        }
        if let url = bundleIDs.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            return url
        }
        let chromeAppsFolder = applicationsFolder.appending(path: "Chrome Apps.localized")
        return chromeAppNames.lazy.map { chromeAppsFolder.appending(path: $0 + ".app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func open(_ app: App) {
        if app.isWebsite {
            NSWorkspace.shared.open(app.url)
        } else {
            NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// The top bar's cog: a menu at the pointer for the Mac's System Settings or A-Worthy Desktop's own.
@MainActor
enum SettingsMenu {
    static func show(openManager: @escaping () -> Void) {
        let menu = NSMenu()
        let system = NSMenuItem(title: "System Settings…", action: #selector(Target.run(_:)), keyEquivalent: "")
        system.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        system.representedObject = Target.Box {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/System Settings.app"),
                                               configuration: .init())
        }
        let own = NSMenuItem(title: "A-Worthy Settings…", action: #selector(Target.run(_:)), keyEquivalent: "")
        own.image = NSImage(systemSymbolName: "swatchpalette", accessibilityDescription: nil)
        own.representedObject = Target.Box(openManager)
        let privacy = NSMenuItem(title: DesktopPrivacy.active ? "Turn off classroom privacy" : "Turn on classroom privacy",
                                 action: #selector(Target.run(_:)), keyEquivalent: "")
        privacy.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
        privacy.representedObject = Target.Box { DesktopPrivacy.toggle() }
        for item in [system, own, privacy] {
            item.target = Target.shared
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @MainActor private final class Target: NSObject {
        static let shared = Target()

        final class Box: NSObject {
            let run: () -> Void
            init(_ run: @escaping () -> Void) { self.run = run }
        }

        @objc func run(_ item: NSMenuItem) { (item.representedObject as? Box)?.run() }
    }
}
