import AppKit
import Combine
import DesktopCore
import ImageIO
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

public enum MascotCorner: String, CaseIterable, Codable, Identifiable {
    case bottomRight, bottomLeft, topRight, topLeft

    public var id: Self { self }

    public var label: String {
        switch self {
        case .bottomRight: "Bottom right"
        case .bottomLeft: "Bottom left"
        case .topRight: "Top right"
        case .topLeft: "Top left"
        }
    }
}

public enum MascotSticker: String, CaseIterable, Codable, Identifiable {
    case reading, cheer, wave, celebrate, fishing, login, dad

    public var id: Self { self }
    public var assetKey: String { "sticker-" + rawValue }
    public var label: String {
        switch self {
        case .reading: "Reading"
        case .cheer: "Cheering"
        case .wave: "Waving"
        case .celebrate: "Celebrating"
        case .fishing: "Fishing"
        case .login: "Welcome"
        case .dad: "Dad"
        }
    }
}

/// Safari assigns a different bundle identifier to each installation of a web app.
enum AdventureWebApp {
    static let name = "A-Worthy Adventure"
    static let chromeID = "com.google.Chrome.app.bkjpalbohhapmgbcjilbjhnkmejojdam"

    static func safariURL(in applications: URL) -> URL? {
        let url = applications.appending(path: "\(name).app", directoryHint: .isDirectory)
        guard let bundle = Bundle(url: url), LauncherEntry.isSafariWebApp(bundle),
              let manifest = bundle.object(forInfoDictionaryKey: "Manifest") as? [String: Any],
              let address = manifest["start_url"] as? String, let start = URL(string: address),
              start.scheme == "https", start.host == "adventure.a-worthy.com"
        else { return nil }
        return url
    }
}

struct LauncherEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let path: String
    let bundleID: String
    let bookmark: Data
    var favorite = false
    var icon: Data?

    func applicationURL(applicationsFolder: URL = URL.homeDirectory.appending(path: "Applications")) -> URL? {
        // Keep the existing tile, artwork and favourites even if its Chrome bookmark is stale.
        if bundleID == AdventureWebApp.chromeID, let safari = AdventureWebApp.safariURL(in: applicationsFolder) {
            return safari
        }
        var stale = false
        let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutMounting, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        let original = URL(fileURLWithPath: path, isDirectory: true)
        return [resolved, original].compactMap { $0 }.first { Self.applicationIdentifier($0) == bundleID }
    }

    func referencesApplication(at url: URL) -> Bool {
        guard let saved = applicationURL() else { return false }
        if saved.path == url.path { return true }
        guard let savedIdentity = Self.fileIdentity(saved), let newIdentity = Self.fileIdentity(url) else { return false }
        return savedIdentity == newIdentity
    }

    static func fileIdentity(_ url: URL) -> AnyHashable? {
        (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? AnyHashable
    }

    static func isSafariWebApp(_ bundle: Bundle) -> Bool {
        let template = bundle.object(forInfoDictionaryKey: "LSTemplateApplicationParameters") as? [String: Any]
        return bundle.bundleIdentifier?.hasPrefix("com.apple.Safari.WebApp.") == true
            && template?["CFBundleIdentifier"] as? String == "com.apple.Safari.WebApp"
    }

    static func applicationIdentifier(_ url: URL) -> String? {
        // Safari's Add to Dock templates can use AAPL instead of the usual APPL.
        guard url.isFileURL, url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              let type = bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String,
              type == "APPL" || (type == "AAPL" && isSafariWebApp(bundle))
        else { return nil }
        return bundle.bundleIdentifier
    }
}

struct DesktopFeaturesPalette: Equatable {
    var accent: NSColor
    var surface: NSColor
    var foreground: NSColor
    var dark: Bool
    var accentInk: NSColor? = nil

    static func standard(dark: Bool) -> Self {
        .init(
            accent: NSColor(srgbRed: 192 / 255, green: 57 / 255, blue: 43 / 255, alpha: 1),
            surface: dark ? NSColor(srgbRed: 35 / 255, green: 34 / 255, blue: 32 / 255, alpha: 1) : .white,
            foreground: dark ? NSColor(srgbRed: 240 / 255, green: 238 / 255, blue: 232 / 255, alpha: 1)
                : NSColor(srgbRed: 28 / 255, green: 27 / 255, blue: 25 / 255, alpha: 1),
            dark: dark
        )
    }

    var outline: Color {
        dark ? Color(nsColor: foreground).opacity(0.26)
            : Color(red: 34 / 255, green: 48 / 255, blue: 74 / 255)
    }

    var fieldOutline: Color { dark ? Color(nsColor: foreground).opacity(0.40) : outline }

    var shadow: Color {
        dark ? .black.opacity(0.42) : outline.opacity(0.14)
    }

    var focus: Color {
        if let accentInk { return Color(nsColor: accentInk) }
        return dark ? Color(red: 228 / 255, green: 121 / 255, blue: 108 / 255) : Color(nsColor: accent)
    }
}

@MainActor
public final class DesktopFeaturesController: NSObject, ObservableObject {
    private struct Preferences: Codable, Equatable {
        var menuBarVisible = false
        var topBarVisible: Bool?
        var fitWindowsBelowTopBar: Bool?
        var mascotVisible = false
        var mascotCorner: MascotCorner = .bottomRight
        var mascotSticker: MascotSticker?
        var applications: [LauncherEntry] = []
        // Added after version 1 shipped. Optional so older preference files still decode.
        var launcherHotkey: LauncherHotkey?
        var shortcuts: [LauncherShortcut]?
        var modes: [WorkMode]?
        var activeModeID: UUID?
        var agendaVisible: Bool?
        var launchAtLogin: Bool?
        var watermarkVisible: Bool?
        var autoModes: Bool?
        var lessonNudges: Bool?
        var studentFoldersPath: String?
        var dockVisible: Bool?
        var dockAutoHide: Bool?
    }

    private struct Settings: Codable {
        var version = 1
        var original = Preferences()
        var current = Preferences()
    }

    static func validateSnapshot(_ data: Data) throws {
        guard try JSONDecoder().decode(Settings.self, from: data).version == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func snapshotPreferences(_ incoming: Data?, preserving current: Data?) throws -> Data? {
        guard let current else { return incoming }
        var active = try JSONDecoder().decode(Settings.self, from: current)
        var preferences = try incoming.map { try JSONDecoder().decode(Settings.self, from: $0).current } ?? Preferences()
        preferences.launchAtLogin = active.current.launchAtLogin
        active.current = preferences
        return try JSONEncoder().encode(active)
    }

    private enum FeatureError: LocalizedError {
        case invalidStorage, appLimit, invalidApplication, invalidIcon, missingMascot, unavailableApplication, demo
        case shortcutLimit, unavailableShortcut, unknownMode, lastShortcut

        var errorDescription: String? {
            switch self {
            case .invalidStorage: "The launcher and companion preferences could not be read. Keep the existing file for recovery."
            case .appLimit: "The launcher can hold up to 64 applications."
            case .invalidApplication: "Choose an installed macOS application."
            case .invalidIcon: "Choose a readable image no larger than 10 MB."
            case .missingMascot: "The Baby A-Worthling artwork is unavailable in this build."
            case .unavailableApplication: "The application moved or is no longer installed. Add it from its current location."
            case .demo: "Application launches are disabled in preview mode."
            case .shortcutLimit: "The launcher can hold up to 64 shortcuts."
            case .unavailableShortcut: "The folder or file moved or was deleted. Add it again from its current location."
            case .unknownMode: "That work mode no longer exists."
            case .lastShortcut: "Keep at least one shortcut in each work mode."
            }
        }
    }

    private let storageURL: URL?
    private let demoMode: Bool
    private var storageBlocked = false
    private let mascot: MascotPresentation
    private let topBar: TopBarPresentation
    private let dock = DockPresentation()
    private var panelVisibility: DesktopPanelVisibility?
    var workspacePreferences: WorkspacePreferences { dock.workspaceModel.workspaces }
    private let desktopWatcher = DesktopSpaceObserver()

    /// Reports the Mission Control number of each ordinary desktop as it becomes active, whether or
    /// not the A-Worthy dock is on. Nothing is reported while macOS leaves the number unclear.
    public func watchDesktops(_ onChange: @escaping @MainActor (Int) -> Void) {
        guard !demoMode else { return }
        desktopWatcher.start { number in
            if let number { onChange(number) }
        }
    }

    public func stopWatchingDesktops() { desktopWatcher.stop() }

    /// The active ordinary desktop's Mission Control number, when macOS reports it clearly.
    public var currentDesktop: Int? { demoMode ? nil : DesktopSpaceObserver.currentDesktop() }

    /// Call after the desktop picture may have changed, so the framed launcher photo follows it.
    public func desktopPictureChanged() { topBar.refreshDesktopPhoto() }

    @objc private func privacyChanged() {
        objectWillChange.send()
        dock.workspaceModel.objectWillChange.send()
        topBar.refreshDesktopPhoto()
        if DesktopPrivacy.active {
            lastError = nil
            notice = nil
            statusPopover?.performClose(nil)
        }
    }

    public func repairIfNeeded(on desktop: Int) -> Bool {
        guard !demoMode, dockVisible, topBarVisible, NSEvent.pressedMouseButtons == 0,
              NSScreen.screens.count == 1, !NSApp.isHidden, currentDesktop == desktop,
              !DesktopPanelVisibility.shouldHide(for: NSApp.currentSystemPresentationOptions),
              !DesktopSpaceObserver.hasVisibleFullScreen() else { return false }
        // Re-register existing panels only. Never run system Dock setup, launch
        // apps, change a Space, or focus the manager as part of recovery.
        panelVisibility?.repair()
        return panelVisibility != nil
    }

    public func repairPanels() {
        guard !demoMode else { return }
        if topBarVisible { synchronizeTopBar() }
        if dockVisible {
            dock.show(palette: palette ?? .standard(dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua))
        }
        panelVisibility?.repair()
    }

    private func openClassFiles() {
        guard !demoMode else { return }
        if let folder = dock.workspaceModel.lessonStudentFolder ?? lessonFolder ?? dock.workspaceModel.materialsFolder ?? studentFoldersRoot,
           FileManager.default.fileExists(atPath: folder.path), NSWorkspace.shared.open(folder) { return }
        dock.workspaceModel.chooseTeachingFolder()
    }

    var liveControls: Bool { !demoMode }

    func execute(_ command: DesktopCommand) {
        guard !demoMode else { return }
        let model = dock.workspaceModel
        if command.needsFiles && DesktopPrivacy.active {
            lastError = "Turn off classroom privacy to browse files."
            return
        }
        lastError = nil
        func inbox(_ request: InboxCommand) {
            hideLauncher()
            model.inbox.prepare(request)
            showInbox()
        }
        switch command {
        case .split: hideLauncher(); DesktopProjects.arrange()
        case .restoreLayout: hideLauncher(); DesktopProjects.restoreLayout()
        case .saveLayout: hideLauncher(); DesktopProjects.saveLayout()
        case .shield(let on): hideLauncher(); DesktopPrivacy.shared.set(on)
        case .repair: hideLauncher(); repairPanels()
        case .project(let name):
            guard DesktopProjects.resume(name) else {
                lastError = "Check the project targets in Workspaces."
                return
            }
            hideLauncher()
        case .teach(let minutes):
            guard dockVisible else { lastError = "Turn on the A-Worthy Dock before starting Teach."; return }
            guard !model.teaching else { lastError = "A lesson is already running."; return }
            hideLauncher()
            model.beginLesson(minutes: minutes)
        case .stopTeaching:
            guard model.teaching else { lastError = "No lesson is running."; return }
            hideLauncher()
            model.toggleTeaching()
        case .duplicates: inbox(.duplicates)
        case .shelf: inbox(.shelf)
        case .favourites: inbox(.favourites)
        case .outputs(let days, let only, let term): inbox(.outputs(daysAgo: days, claudeOnly: only, search: term))
        case .documents(let days, let term): inbox(.recent(daysAgo: days, search: term))
        }
    }

    public func showInbox() {
        guard !demoMode else { return }
        dock.workspaceModel.showInbox(palette: palette ?? .standard(dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua))
    }
    private let watermark = WatermarkPresentation()
    private let notifier = LessonNotifier()
    private var notifierPrepared = false
    private var lessonTimer: Timer?
    private var scheduleUpdates: AnyCancellable?
    private var nudged = Set<String>()
    private var lastScheduled: ScheduledMode?
    /// Subfolders of the student folders location, by name.
    @Published public private(set) var studentFolders: [String: URL] = [:]
    private var brandArtworkURLs: (mark: URL?, watermark: URL?) = (nil, nil)
    private var brandMark: NSImage?
    private var watermarkImage: NSImage?
    private let hotkey = GlobalHotkey()
    private var appliedLoginPreference: Bool?
    private var failedHotkey: LauncherHotkey?
    private var agendaUpdates: AnyCancellable?
    let agenda = AgendaProvider()
    @Published public private(set) var loginItemStatus: SMAppService.Status = .notRegistered
    private var statusItem: NSStatusItem?
    private var statusPopover: NSPopover?
    private var launcherWindow: NSPanel?
    private var iconCache: [UUID: NSImage] = [:]
    private var themeIconURL: URL?
    private var stickerURLs: [String: URL] = [:]
    @Published private var stickers: [MascotSticker: NSImage] = [:]
    @Published private var settings = Settings()
    @Published private(set) var palette: DesktopFeaturesPalette?
    @Published private(set) var themeIcon: Data?
    @Published public private(set) var lastError: String?
    /// A short confirmation shown in the launcher footer, such as how many screenshots were filed.
    @Published public private(set) var notice: String?
    /// Counts each time the launcher is opened, so its view can start a fresh search.
    @Published public private(set) var launcherOpenCount = 0
    private var launcherResignObserver: NSObjectProtocol?
    public var onOpenManager: (() -> Void)?
    /// Called when a work mode asks for a different A-Worthy appearance.
    public var onModeAppearance: ((ModeAppearance) -> Void)?
    /// Called when today's agenda changes, so the app can share it with the widget.
    public var onAgendaChange: ((AgendaSnapshot) -> Void)? {
        get { agenda.onChange }
        set { agenda.onChange = newValue }
    }

    public var launcherHotkey: LauncherHotkey? { settings.current.launcherHotkey }
    public var agendaVisible: Bool { settings.current.agendaVisible == true }
    public var agendaAccess: AgendaAccess { agenda.access }
    public var agendaSnapshot: AgendaSnapshot { agenda.snapshot }
    public var launchAtLogin: Bool { settings.current.launchAtLogin == true }
    public var shortcuts: [LauncherShortcut] { settings.current.shortcuts ?? [] }
    public var modes: [WorkMode] { settings.current.modes ?? WorkMode.defaults }
    public var activeMode: WorkMode? { modes.first { $0.id == settings.current.activeModeID } }
    /// Shortcuts the launcher shows in the active work mode.
    public var visibleShortcuts: [LauncherShortcut] {
        guard let activeMode else { return shortcuts }
        let visible = activeMode.resolve(applications: applications.map(\.id), shortcuts: shortcuts.map(\.id))
            .visibleShortcuts
        return shortcuts.filter { visible.contains($0.id) }
    }

    public var menuBarVisible: Bool { settings.current.menuBarVisible }
    public var topBarVisible: Bool { settings.current.topBarVisible == true }
    public var fitWindowsBelowTopBar: Bool { settings.current.fitWindowsBelowTopBar == true }
    public var windowAccessAllowed: Bool { DockBadgeReader.isAllowed }
    public var dockVisible: Bool { settings.current.dockVisible == true }
    public var dockAutoHide: Bool { settings.current.dockAutoHide == true }
    public var watermarkVisible: Bool { settings.current.watermarkVisible == true }
    public var autoModes: Bool { settings.current.autoModes == true }
    public var lessonNudges: Bool { settings.current.lessonNudges == true }
    /// The chosen student folders location, or else iCloud Drive's "02 Students" when it exists.
    public var studentFoldersRoot: URL? {
        if let path = settings.current.studentFoldersPath { return URL(fileURLWithPath: path, isDirectory: true) }
        return demoMode ? nil : Self.defaultStudentFolders
    }
    static var defaultStudentFolders: URL? {
        let url = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs/02 Students",
                                              directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    /// Whether the active theme has a logo to draw across the desktop.
    public var watermarkAvailable: Bool { watermarkImage != nil }
    public var mascotVisible: Bool { settings.current.mascotVisible }
    public var mascotCorner: MascotCorner { settings.current.mascotCorner }
    public var availableMascotStickers: [MascotSticker] { MascotSticker.allCases.filter { stickers[$0] != nil } }
    public var mascotSticker: MascotSticker? {
        if let saved = settings.current.mascotSticker, stickers[saved] != nil { return saved }
        return availableMascotStickers.first
    }
    public var mascotPreviewImage: NSImage? { selectedStickerImage ?? mascot.legacyPreviewImage }
    public var mascotAvailable: Bool { mascotPreviewImage != nil }
    private var selectedStickerImage: NSImage? { mascotSticker.flatMap { stickers[$0] } }
    public var hasChangesToRestore: Bool { settings.current != settings.original }
    var applications: [LauncherEntry] { settings.current.applications }

    public init(storageURL: URL? = nil, spriteURL: URL? = nil, demoMode: Bool = false,
                stickerURLs: [String: URL] = [:], renewal: InboxRenewalIndicator? = nil) {
        self.demoMode = demoMode
        self.storageURL = storageURL ?? (demoMode ? nil : URL.applicationSupportDirectory
            .appending(path: "A-Worthy Desktop", directoryHint: .isDirectory)
            .appending(path: "desktop-features.json"))
        mascot = MascotPresentation(spriteURL: spriteURL)
        topBar = TopBarPresentation(settingsDirectory: demoMode ? nil : self.storageURL?.deletingLastPathComponent(),
                                     renewal: renewal)
        super.init()
        if !demoMode {
            DesktopReadability.load()
            DesktopPrivacy.shared.start()
            QuickClipboard.shared.start()
            WindowSnapController.shared.start()
            NotificationCenter.default.addObserver(self, selector: #selector(privacyChanged),
                name: .desktopPrivacyChanged, object: nil)
            panelVisibility = DesktopPanelVisibility { [weak self] hidden in
                self?.topBar.setHiddenForFullScreen(hidden)
                self?.dock.setHiddenForFullScreen(hidden)
            }
        }
        if let url = self.storageURL, FileManager.default.fileExists(atPath: url.path) {
            do {
                let stored = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: url))
                guard stored.version == 1 else { throw FeatureError.invalidStorage }
                settings = stored
            } catch {
                storageBlocked = true
                lastError = FeatureError.invalidStorage.localizedDescription
            }
        }
        loadStickerURLs(stickerURLs)
        appliedLoginPreference = launchAtLogin
        // Views that observe this controller also redraw when calendar access or the agenda changes.
        agendaUpdates = agenda.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
        scheduleUpdates = agenda.$snapshot.dropFirst().sink { [weak self] snapshot in
            MainActor.assumeIsolated { _ = self?.evaluateLessons(events: snapshot.events) }
        }
        // SwiftUI builds this controller inside a view-graph update (@StateObject). Laying out the
        // top bar's hosting view synchronously there aborts in AttributeGraph, so wait one turn.
        DispatchQueue.main.async { [weak self] in
            self?.refreshStudentFolders()
            self?.synchronizePresentations()
        }
    }

    public func setPalette(accent: NSColor, surface: NSColor, foreground: NSColor, dark: Bool, accentInk: NSColor? = nil) {
        let next = DesktopFeaturesPalette(
            accent: accent, surface: surface, foreground: foreground, dark: dark, accentInk: accentInk
        )
        if palette != next {
            palette = next
            synchronizeTopBar()
            synchronizeDock()
            synchronizeWatermark()
        }
    }

    /// The theme can supply artwork for the launcher, menu bar and desktop watermark.
    public func setBrandArtwork(mark: URL?, watermark: URL?) {
        guard brandArtworkURLs.mark != mark || brandArtworkURLs.watermark != watermark else { return }
        brandArtworkURLs = (mark, watermark)
        brandMark = mark.flatMap(NSImage.init(contentsOf:)).map { EducationMark.template($0) }
        statusItem?.button?.image = EducationMark.statusIcon(for: brandMark)
        watermarkImage = watermark.flatMap(NSImage.init(contentsOf:))
        objectWillChange.send()
        synchronizeTopBar()
        synchronizeDock()
        synchronizeWatermark()
    }

    public func setThemeIcon(_ url: URL?) {
        guard themeIconURL != url else { return }
        themeIconURL = url
        themeIcon = url.flatMap { try? Self.readIcon($0) }
    }

    public func setStickerURLs(_ urls: [String: URL]) {
        guard urls != stickerURLs else { return }
        loadStickerURLs(urls)
        synchronizePresentations()
    }

    public func setMascotSticker(_ sticker: MascotSticker) {
        guard stickers[sticker] != nil, sticker != mascotSticker else { return }
        modify { $0.mascotSticker = sticker }
    }

    public func setMenuBarVisible(_ visible: Bool) {
        modify { $0.menuBarVisible = visible }
    }

    public func setTopBarVisible(_ visible: Bool) {
        modify { $0.topBarVisible = visible ? true : nil }
    }

    public func setFitWindowsBelowTopBar(_ enabled: Bool) {
        modify { $0.fitWindowsBelowTopBar = enabled ? true : nil }
    }

    public func requestWindowAccess() {
        if !demoMode { DockBadgeReader.requestAccess() }
    }

    /// Turns the A-Worthy dock on or off. On, the macOS Dock waits behind it holding space so windows stay
    /// above it; off, the macOS Dock goes back to how it was.
    public func setDockVisible(_ visible: Bool) {
        modify { $0.dockVisible = visible ? true : nil }
    }

    /// Hides the A-Worthy dock until the pointer reaches the bottom of the screen, giving windows the
    /// full height. The macOS Dock then holds no space and stays out of sight.
    public func setDockAutoHide(_ autoHide: Bool) {
        modify { $0.dockAutoHide = autoHide ? true : nil }
    }

    /// Turns on several features with one save. A false value leaves that feature as it is.
    /// Lessons means today's agenda and the notification before a lesson.
    public func turnOn(dock: Bool, topBar: Bool, lessons: Bool) {
        modify {
            if dock { $0.dockVisible = true }
            if topBar { $0.topBarVisible = true }
            if lessons {
                $0.agendaVisible = true
                $0.lessonNudges = true
            }
        }
    }

    public func setWatermarkVisible(_ visible: Bool) {
        modify { $0.watermarkVisible = visible ? true : nil }
    }

    public func setMascotVisible(_ visible: Bool) {
        guard !visible || mascotAvailable else {
            lastError = FeatureError.missingMascot.localizedDescription
            return
        }
        modify { $0.mascotVisible = visible }
    }

    public func setMascotCorner(_ corner: MascotCorner) {
        modify { $0.mascotCorner = corner }
    }

    public func playMascotAnimation() {
        guard !demoMode, mascotVisible else { return }
        mascot.playBurst()
    }

    public func pauseMascotAnimation() {
        mascot.stopBurst()
    }

    // MARK: Launcher shortcut, login and agenda

    /// Sets the key combination that opens the launcher from any app. `nil` turns it off.
    public func setLauncherHotkey(_ hotkey: LauncherHotkey?) {
        modify { $0.launcherHotkey = hotkey }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        modify { $0.launchAtLogin = enabled ? true : nil }
    }

    public func openLoginItemsSettings() {
        LoginItem.openSettings()
    }

    public func setAgendaVisible(_ visible: Bool) {
        modify { $0.agendaVisible = visible ? true : nil }
    }

    // MARK: Lessons

    public func setAutoModes(_ enabled: Bool) {
        lastScheduled = nil
        modify { $0.autoModes = enabled ? true : nil }
        if enabled { evaluateLessons(events: agenda.snapshot.events) }
    }

    public func setLessonNudges(_ enabled: Bool) {
        modify { $0.lessonNudges = enabled ? true : nil }
    }

    public func setStudentFoldersRoot(_ url: URL?) {
        modify { $0.studentFoldersPath = url?.path }
        refreshStudentFolders()
    }

    public func chooseStudentFoldersRoot() {
        guard !demoMode else { return }
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = studentFoldersRoot ?? URL.homeDirectory
        panel.prompt = "Use Folder"
        panel.message = "Choose the folder that holds one subfolder per student or class."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setStudentFoldersRoot(url)
        }
    }

    /// Re-reads the student folders location. Hidden folders and packages are skipped.
    // MARK: Desktop tidying

    /// Where tidied captures go: Pictures › Screenshots, also where new screenshots are saved.
    static var screenshotsFolder: URL { URL.picturesDirectory.appending(path: "Screenshots", directoryHint: .isDirectory) }

    private func desktopCaptures() -> [(name: String, created: Date)] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: URL.desktopDirectory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return items.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  DesktopTidy.isCapture(url.lastPathComponent) else { return nil }
            return (url.lastPathComponent, values.creationDate ?? .distantPast)
        }
    }

    /// How many screenshots and recordings "Tidy desktop" would move now.
    func desktopCaptureCount() -> Int {
        DesktopTidy.plan(desktopCaptures()).count
    }

    /// Moves desktop screenshots and recordings into Pictures › Screenshots › <month>. Nothing is deleted,
    /// and a name already used in the month folder gets a number added.
    @discardableResult
    func tidyDesktop() -> Int {
        lastError = nil
        let fileManager = FileManager.default
        var moved = 0
        for move in DesktopTidy.plan(desktopCaptures()) {
            let folder = Self.screenshotsFolder.appending(path: move.folder, directoryHint: .isDirectory)
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                let taken = Set((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [])
                let target = folder.appending(path: DesktopTidy.uniqueName(move.name, taken: taken))
                try fileManager.moveItem(at: URL.desktopDirectory.appending(path: move.name), to: target)
                moved += 1
            } catch {
                lastError = "Some screenshots could not be moved: " + error.localizedDescription
            }
        }
        notice = moved == 0 ? "No screenshots to tidy." : "Filed \(moved) screenshot\(moved == 1 ? "" : "s") in Pictures › Screenshots."
        return moved
    }

    // MARK: Search learning

    /// Which results were opened for each launcher search, kept beside the launcher settings.
    private(set) lazy var learnedSearches: LearnedChoices = {
        guard let url = searchHistoryURL, let data = try? Data(contentsOf: url),
              let learned = try? JSONDecoder().decode(LearnedChoices.self, from: data) else { return LearnedChoices() }
        return learned
    }()

    private var searchHistoryURL: URL? {
        storageURL?.deletingLastPathComponent().appending(path: "search-history.json")
    }

    /// Remembers the result opened for a search, so it ranks higher for that search next time.
    func recordSearchChoice(query: String, resultID: String) {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        learnedSearches.record(query: query, resultID: resultID)
        guard let url = searchHistoryURL, let data = try? JSONEncoder().encode(learnedSearches) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// The student folder of the lesson under way or starting within 30 minutes.
    var lessonFolder: URL? {
        SearchPriority.lessonFolderName(events: agendaSnapshot.events, now: Date(),
                                        folderNames: Array(studentFolders.keys))
            .flatMap { studentFolders[$0] }
    }

    var searchContext: SearchContext {
        SearchContext(learned: learnedSearches,
                      studentRoots: ([studentFoldersRoot].compactMap { $0 } + studentFolders.values).map(\.path),
                      lessonFolder: lessonFolder?.path)
    }

    public func refreshStudentFolders() {
        guard let root = studentFoldersRoot,
              let items = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])
        else {
            if !studentFolders.isEmpty { studentFolders = [:] }
            return
        }
        var found: [String: URL] = [:]
        for url in items {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard values?.isDirectory == true, values?.isPackage != true else { continue }
            found[url.lastPathComponent.trimmingCharacters(in: .whitespaces)] = url
        }
        if found != studentFolders { studentFolders = found }
    }

    /// The student or class folder whose name appears in the event's title.
    public func folder(for event: AgendaEvent) -> URL? {
        StudentFolders.match(eventTitle: event.title, folderNames: Array(studentFolders.keys)).flatMap { studentFolders[$0] }
    }

    /// Opens a file, app, folder or web page found by the launcher's Spotlight search, then hides the launcher.
    public func openSearchResult(_ url: URL) {
        perform {
            guard !demoMode else { throw FeatureError.demo }
            guard ["file", "https", "http", "dict"].contains(url.scheme?.lowercased() ?? ""),
                  NSWorkspace.shared.open(url) else { throw FeatureError.unavailableShortcut }
            launcherWindow?.orderOut(nil)
        }
    }

    /// Shows a search result in Finder, like ⌘Return in Spotlight.
    public func revealInFinder(_ url: URL) {
        guard !demoMode, url.isFileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        launcherWindow?.orderOut(nil)
    }

    /// Opens the student folder for a lesson title, as asked by the next-lesson widget.
    public func openLessonFolder(titled title: String) {
        refreshStudentFolders()
        let lesson = AgendaEvent(title: title, start: Date(), end: Date())
        guard let folder = folder(for: lesson) else {
            lastError = "No student folder matches “\(title)”. Check Companion › Lessons › Student folders."
            return
        }
        openLessonTarget(folder)
    }

    /// Opens a lesson link or a student folder, then hides the launcher.
    public func openLessonTarget(_ url: URL) {
        perform {
            guard !demoMode else { throw FeatureError.demo }
            guard url.isFileURL || LessonLink.isLesson(url), NSWorkspace.shared.open(url) else {
                throw FeatureError.unavailableShortcut
            }
            launcherWindow?.orderOut(nil)
        }
    }

    public func addQuickReminder(_ reminder: QuickReminder) {
        perform {
            guard !demoMode else { throw FeatureError.demo }
            try agenda.addReminder(reminder)
            launcherWindow?.orderOut(nil)
        }
    }

    /// Switches the work mode when the calendar asks for a different one, and nudges lessons about to start.
    /// Returns the events nudged. Runs every 30 seconds while Today is on, and whenever the agenda changes.
    @discardableResult
    func evaluateLessons(events: [AgendaEvent], at now: Date = Date()) -> [AgendaEvent] {
        if autoModes {
            let scheduled = ScheduledMode.at(now, events: events)
            // Only switch on a change, so a mode picked by hand lasts until the next lesson starts or ends.
            if scheduled != lastScheduled {
                lastScheduled = scheduled
                if let mode = modes.first(where: { $0.name.caseInsensitiveCompare(scheduled.modeName) == .orderedSame }),
                   activeMode?.id != mode.id {
                    activateMode(mode.id)
                }
            }
        }
        guard lessonNudges else { return [] }
        let due = LessonNudge.due(events, at: now, alreadyNudged: nudged)
        for event in due {
            nudged.insert(event.occurrenceKey)
            guard !demoMode else { continue }
            notifier.post(event, folder: folder(for: event))
            if mascotVisible && SmartLauncherPreferences.shared.animations { mascot.playBurst() }
        }
        return due
    }

    var lessonActions: LessonActions {
        LessonActions(folder: { [weak self] in self?.folder(for: $0) },
                      open: { [weak self] in self?.openLessonTarget($0) })
    }

    private func synchronizeLessons() {
        guard !demoMode else { return }
        let needed = agendaVisible && (autoModes || lessonNudges)
        if lessonNudges && !notifierPrepared {
            notifier.prepare()
            notifierPrepared = true
        }
        if needed, lessonTimer == nil {
            lessonTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.evaluateLessons(events: self.agenda.snapshot.events)
                }
            }
        } else if !needed {
            lessonTimer?.invalidate()
            lessonTimer = nil
        }
    }

    public func requestAgendaAccess() {
        agenda.requestAccess()
    }

    public func openAgendaPrivacySettings() {
        agenda.openPrivacySettings()
    }

    // MARK: Launcher shortcuts

    /// Adds a folder or a document chosen in Finder.
    public func addShortcut(at url: URL, kind: LauncherShortcut.Kind) throws {
        guard kind != .website else { throw ShortcutError.invalidAddress }
        let item = url.resolvingSymlinksInPath().standardizedFileURL
        let directory = (try item.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
        let isPackage = (try? item.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
        if kind == .folder, !directory || isPackage { throw ShortcutError.notAFolder }
        if kind == .document, directory && !isPackage { throw ShortcutError.notADocument }
        guard !shortcuts.contains(where: { $0.kind == kind && $0.location == item.path }) else { return }
        let shortcut = try LauncherShortcut(name: item.lastPathComponent, kind: kind, location: item.path,
                                            bookmark: try item.bookmarkData(options: [.minimalBookmark]))
        try appendShortcut(shortcut)
    }

    public func addWebsite(name: String?, address: String) throws {
        let shortcut = try LauncherShortcut.website(name: name, address: address)
        guard !shortcuts.contains(where: { $0.kind == .website && $0.location == shortcut.location }) else { return }
        try appendShortcut(shortcut)
    }

    func chooseShortcut(kind: LauncherShortcut.Kind) {
        guard !demoMode, kind != .website else { return }
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = kind == .folder
        panel.canChooseFiles = kind == .document
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL.homeDirectory
        panel.prompt = "Add"
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            self?.perform {
                for url in panel.urls { try self?.addShortcut(at: url, kind: kind) }
            }
        }
    }

    func removeShortcut(_ shortcut: LauncherShortcut) {
        modify { preferences in
            preferences.shortcuts = (preferences.shortcuts ?? []).filter { $0.id != shortcut.id }
            if preferences.shortcuts?.isEmpty == true { preferences.shortcuts = nil }
        }
    }

    func icon(for shortcut: LauncherShortcut) -> NSImage {
        if shortcut.kind != .website, let url = Self.resolve(shortcut) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: shortcut.kind.symbol, accessibilityDescription: nil) ?? NSImage()
    }

    func open(_ shortcut: LauncherShortcut) {
        perform {
            guard !demoMode else { throw FeatureError.demo }
            let target: URL?
            switch shortcut.kind {
            case .website: target = URL(string: shortcut.location)
            case .folder, .document: target = Self.resolve(shortcut)
            }
            guard let target else { throw FeatureError.unavailableShortcut }
            guard NSWorkspace.shared.open(target) else { throw FeatureError.unavailableShortcut }
            launcherWindow?.orderOut(nil)
        }
    }

    private func appendShortcut(_ shortcut: LauncherShortcut) throws {
        var next = settings
        var list = next.current.shortcuts ?? []
        guard list.count < 64 else { throw FeatureError.shortcutLimit }
        list.append(shortcut)
        next.current.shortcuts = list
        // Modes with an explicit list would otherwise hide the new shortcut until it is searched for.
        if let modes = next.current.modes {
            next.current.modes = modes.map { mode in
                var updated = mode
                if !updated.shortcuts.isEmpty { updated.shortcuts.append(shortcut.id) }
                return updated
            }
        }
        try save(next)
    }

    private static func resolve(_ shortcut: LauncherShortcut) -> URL? {
        var stale = false
        let resolved = shortcut.bookmark.flatMap {
            try? URL(resolvingBookmarkData: $0, options: [.withoutMounting, .withoutUI], relativeTo: nil,
                     bookmarkDataIsStale: &stale)
        }
        let original = URL(fileURLWithPath: shortcut.location)
        return [resolved, original].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: Work modes

    /// Switches the launcher favourites and visible shortcuts to the mode, then applies its appearance.
    public func activateMode(_ id: UUID) {
        perform {
            guard let mode = modes.first(where: { $0.id == id }) else { throw FeatureError.unknownMode }
            var next = settings
            let resolved = mode.resolve(applications: applications.map(\.id), shortcuts: shortcuts.map(\.id))
            for index in next.current.applications.indices {
                next.current.applications[index].favorite = resolved.favorites.contains(next.current.applications[index].id)
            }
            next.current.modes = modes
            next.current.activeModeID = id
            try save(next)
            if mode.appearance != .unchanged { onModeAppearance?(mode.appearance) }
        }
    }

    /// Leaves the current mode. Favourites stay as they are and every shortcut is shown.
    public func clearActiveMode() {
        modify { $0.activeModeID = nil }
    }

    /// Records the current favourites and visible shortcuts in the mode.
    public func updateMode(_ id: UUID) {
        perform {
            guard let index = modes.firstIndex(where: { $0.id == id }) else { throw FeatureError.unknownMode }
            var list = modes
            let visible = visibleShortcuts.map(\.id)
            // Store "show all" as an empty list, so shortcuts added later stay visible in this mode.
            list[index] = list[index].capturing(favorites: applications.filter(\.favorite).map(\.id),
                                                shortcuts: visible.count == shortcuts.count ? [] : visible)
            var next = settings
            next.current.modes = list
            try save(next)
        }
    }

    public func setModeAppearance(_ appearance: ModeAppearance, for id: UUID) {
        perform {
            guard let index = modes.firstIndex(where: { $0.id == id }) else { throw FeatureError.unknownMode }
            var list = modes
            list[index].appearance = appearance
            var next = settings
            next.current.modes = list
            try save(next)
        }
    }

    func isShortcut(_ shortcut: LauncherShortcut, visibleIn mode: WorkMode) -> Bool {
        mode.resolve(applications: [], shortcuts: shortcuts.map(\.id)).visibleShortcuts.contains(shortcut.id)
    }

    /// Shows or hides a shortcut in a mode. An empty list means "show all", so the last visible
    /// shortcut cannot be hidden.
    func setShortcut(_ shortcut: LauncherShortcut, visible: Bool, inMode id: UUID) {
        perform {
            guard let index = modes.firstIndex(where: { $0.id == id }) else { throw FeatureError.unknownMode }
            let all = shortcuts.map(\.id)
            var shown = Set(modes[index].resolve(applications: [], shortcuts: all).visibleShortcuts)
            if visible { shown.insert(shortcut.id) } else { shown.remove(shortcut.id) }
            guard !shown.isEmpty else { throw FeatureError.lastShortcut }
            var list = modes
            list[index].shortcuts = shown.count == all.count ? [] : all.filter(shown.contains)
            var next = settings
            next.current.modes = list
            try save(next)
        }
    }

    public func restoreOriginals() throws {
        lastError = nil
        do {
            var next = settings
            next.current = next.original
            try save(next)
            if !demoMode { QuickClipboard.shared.disable() }
            statusPopover?.performClose(nil)
            launcherWindow?.orderOut(nil)
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func showLauncher() {
        guard !demoMode else { return }
        if launcherWindow == nil {
            let window = LauncherPanel(
                contentRect: NSRect(x: 0, y: 0, width: LauncherMetrics.width, height: 222),
                // Non-activating, as Spotlight is: the panel takes the keyboard straight away without
                // bringing the whole app forward, which macOS may refuse to a background app.
                styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            window.title = "A-Worthy Launcher"
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            // Open on whichever desktop Space is active, including over full-screen apps.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.level = .floating
            let hosting = NSHostingController(rootView: DesktopLauncherView(controller: self))
            hosting.sizingOptions = []
            window.contentViewController = hosting
            launcherResignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideLauncherAfterLosingFocus() }
            }
            launcherWindow = window
        }
        statusPopover?.performClose(nil)
        refreshStudentFolders()
        notice = nil
        if let launcherWindow, !launcherWindow.isVisible { placeLauncher(launcherWindow) }
        launcherWindow?.makeKeyAndOrderFront(nil)
        launcherOpenCount += 1
    }

    /// Centres the launcher near the top of the screen with the pointer, where Spotlight opens.
    private func placeLauncher(_ window: NSWindow) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return window.center() }
        // The hosting view may not have sized the window yet, so place it at the launcher's own width.
        let size = NSSize(width: LauncherMetrics.width, height: max(window.frame.height, 160))
        window.setFrame(LauncherPlacement.frame(in: visible, size: size), display: false)
    }

    /// Resizes the launcher to fit its content, keeping its top edge still so results grow downward.
    func fitLauncher(height: CGFloat) {
        guard let launcherWindow, abs(launcherWindow.frame.height - height) > 0.5 else { return }
        var frame = launcherWindow.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        launcherWindow.setFrame(frame, display: true)
        launcherWindow.invalidateShadow()
    }

    /// Hides the launcher when the user clicks elsewhere, as Spotlight does, but not while its own sheet is open.
    private func hideLauncherAfterLosingFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.launcherWindow, window.isVisible, !window.isKeyWindow,
                  window.attachedSheet == nil, NSApp.keyWindow?.sheetParent !== window else { return }
            window.orderOut(nil)
        }
    }

    /// Opens the launcher, or hides it when it is already the front window.
    func toggleLauncher() {
        if let launcherWindow, launcherWindow.isVisible, launcherWindow.isKeyWindow {
            hideLauncher()
        } else {
            showLauncher()
        }
    }

    func hideLauncher() {
        launcherWindow?.orderOut(nil)
    }

    func chooseApplications() {
        guard !demoMode else { return }
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add"
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            self?.perform { try self?.addApplications(panel.urls) }
        }
    }

    public func addApplications(_ urls: [URL]) throws {
        lastError = nil
        var next = settings
        for item in urls {
            let url = item.resolvingSymlinksInPath().standardizedFileURL
            guard let bundleID = LauncherEntry.applicationIdentifier(url) else { throw FeatureError.invalidApplication }
            guard !next.current.applications.contains(where: { $0.referencesApplication(at: url) }) else { continue }
            guard next.current.applications.count < 64 else { throw FeatureError.appLimit }
            let name = (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let bookmark = try url.bookmarkData(options: [.minimalBookmark])
            next.current.applications.append(
                .init(id: UUID(), name: name, path: url.path, bundleID: bundleID, bookmark: bookmark)
            )
        }
        try save(next)
    }

    func toggleFavorite(_ entry: LauncherEntry) {
        modify { preferences in
            guard let index = preferences.applications.firstIndex(where: { $0.id == entry.id }) else { return }
            preferences.applications[index].favorite.toggle()
        }
    }

    func remove(_ entry: LauncherEntry) {
        modify { $0.applications.removeAll { $0.id == entry.id } }
    }

    func clearIcon(for entry: LauncherEntry) {
        setIcon(nil, for: entry)
    }

    func useThemeIcon(for entry: LauncherEntry) {
        if let themeIcon { setIcon(themeIcon, for: entry) }
    }

    func chooseIcon(for entry: LauncherEntry) {
        guard !demoMode else { return }
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.prompt = "Use Icon"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.perform {
                self?.setIcon(try Self.readIcon(url), for: entry)
            }
        }
    }

    func icon(for entry: LauncherEntry) -> NSImage {
        if let cached = iconCache[entry.id] { return cached }
        let image: NSImage
        if let data = entry.icon, let custom = NSImage(data: data) {
            image = custom
        } else if let app = entry.applicationURL() {
            image = NSWorkspace.shared.icon(forFile: app.path)
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[entry.id] = image
        return image
    }

    func launch(_ entry: LauncherEntry) {
        perform {
            guard !demoMode else { throw FeatureError.demo }
            guard let url = entry.applicationURL() else { throw FeatureError.unavailableApplication }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
                Task { @MainActor in
                    if let error {
                        self?.lastError = error.localizedDescription
                    } else {
                        self?.launcherWindow?.orderOut(nil)
                    }
                }
            }
        }
    }

    func clearError() {
        lastError = nil
    }

    private func setIcon(_ icon: Data?, for entry: LauncherEntry) {
        modify { preferences in
            guard let index = preferences.applications.firstIndex(where: { $0.id == entry.id }) else { return }
            preferences.applications[index].icon = icon
        }
    }

    private func loadStickerURLs(_ urls: [String: URL]) {
        stickerURLs = urls
        var images: [MascotSticker: NSImage] = [:]
        for sticker in MascotSticker.allCases {
            guard let url = urls[sticker.assetKey], url.isFileURL,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 640,
                  ] as CFDictionary) else { continue }
            images[sticker] = NSImage(cgImage: image, size: .zero)
        }
        stickers = images
    }

    private static func readIcon(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw FeatureError.invalidIcon }
        let properties = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard properties.isRegularFile == true, let bytes = properties.fileSize, bytes <= 10_000_000,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 256,
              ] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:])
        else { throw FeatureError.invalidIcon }
        return data
    }

    private func modify(_ update: (inout Preferences) -> Void) {
        perform {
            var next = settings
            update(&next.current)
            try save(next)
        }
    }

    private func perform(_ operation: () throws -> Void) {
        lastError = nil
        do {
            try operation()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func save(_ next: Settings) throws {
        guard !storageBlocked else { throw FeatureError.invalidStorage }
        guard next.current != settings.current else { return }
        if let storageURL {
            if !demoMode && storageURL.lastPathComponent == "features.json" && Bundle.main.bundleIdentifier == "sg.aworthy.desktop" {
                WorkspaceSnapshots.shared.checkpoint("Before changing desktop settings")
            }
            let parent = storageURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(
                    at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
                )
            }
            try JSONEncoder().encode(next).write(to: storageURL, options: .atomic)
        }
        if next.current.applications != settings.current.applications {
            iconCache.removeAll()
        }
        settings = next
        lastError = nil
        synchronizePresentations()
    }

    private func synchronizePresentations() {
        guard !demoMode else { return }
        if menuBarVisible {
            installStatusItem()
        } else if let statusItem {
            statusPopover?.performClose(nil)
            statusPopover = nil
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        if mascotVisible {
            mascot.show(corner: mascotCorner, sticker: selectedStickerImage)
        } else {
            mascot.hide()
        }
        synchronizeHotkey()
        synchronizeLoginItem()
        if agendaVisible { agenda.start() } else { agenda.stop() }
        synchronizeLessons()
        synchronizeTopBar()
        synchronizeDock()
        synchronizeWatermark()
    }

    private func synchronizeWatermark() {
        guard !demoMode else { return }
        guard watermarkVisible, let watermarkImage else {
            watermark.hide()
            return
        }
        let dark = palette?.dark ?? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        watermark.show(image: watermarkImage, dark: dark)
    }

    private func synchronizeHotkey() {
        guard let launcherHotkey else {
            hotkey.unregister()
            failedHotkey = nil
            return
        }
        // Report a taken combination once, not after every later save.
        guard launcherHotkey != failedHotkey else { return }
        do {
            try hotkey.register(launcherHotkey) { [weak self] in self?.toggleLauncher() }
            failedHotkey = nil
        } catch {
            failedHotkey = launcherHotkey
            lastError = error.localizedDescription
        }
    }

    /// Changes the login item only when the saved choice changes, so a choice made directly in
    /// System Settings › General › Login Items is not overwritten at launch.
    private func synchronizeLoginItem() {
        if appliedLoginPreference != launchAtLogin {
            do {
                try LoginItem.set(launchAtLogin)
                appliedLoginPreference = launchAtLogin
            } catch {
                // Report once. The next attempt happens when the choice changes again.
                appliedLoginPreference = launchAtLogin
                lastError = "macOS did not change the login item: " + error.localizedDescription
            }
        }
        loginItemStatus = LoginItem.status
    }

    private func synchronizeDock() {
        guard !demoMode else { return }
        if dockVisible {
            dock.lessonFolder = { [weak self] in self?.lessonFolder }
            dock.lessons = { [weak self] in self?.agendaSnapshot.events ?? [] }
            SystemDock.takeOver()
            SystemDock.setAutoHide(dockAutoHide)
            dock.autoHide = dockAutoHide
            dock.show(palette: palette ?? .standard(dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua))
        } else {
            dock.hide()
            SystemDock.restore()
        }
    }

    private func synchronizeTopBar() {
        guard !demoMode else { return }
        guard topBarVisible else {
            topBar.hide()
            return
        }
        topBar.show(
            palette: palette ?? .standard(dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua),
            fitWindows: fitWindowsBelowTopBar,
            agenda: agendaVisible ? agenda : nil,
            brandMark: brandMark,
            lessons: lessonActions,
            workspace: dockVisible ? workspacePreferences : nil,
            inbox: { [weak self] in self?.showInbox() },
            classFiles: { [weak self] in self?.openClassFiles() },
            openManager: { [weak self] in self?.onOpenManager?() },
            openLauncher: { [weak self] in self?.showLauncher() }
        )
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = EducationMark.statusIcon(for: brandMark)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.toolTip = "A-Worthy Desktop"
        statusItem = item
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if let statusPopover, statusPopover.isShown {
            statusPopover.performClose(nil)
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: StatusPanel(
            controller: self,
            openManager: { [weak self] in
                self?.statusPopover?.performClose(nil)
                self?.onOpenManager?()
            }
        ))
        statusPopover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}

/// A borderless panel that can still take keyboard focus, for the launcher's search field.
final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
