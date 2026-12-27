import AppKit
import DesktopCore
import DesktopFeatures
import DesktopIntegrations
import DesktopPresentation
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

struct DesktopPreferences: Codable {
    var appearance: AppearanceChoice = .system
    var importedTheme: UUID?
}

@MainActor
private final class PreferenceAdapter: SurfaceAdapter {
    private let url: URL

    init(url: URL) { self.url = url }

    func capture(_ target: DesktopTarget) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func validate(_ state: Data?, for target: DesktopTarget) throws {
        if let state { _ = try JSONDecoder().decode(DesktopPreferences.self, from: state) }
    }

    func write(_ state: Data?, to target: DesktopTarget) throws {
        if let state { try state.write(to: url, options: .atomic) }
        else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

struct SavedTheme: Identifiable {
    let id: UUID
    let name: String
}

struct ManagedPreview: Identifiable {
    let id = UUID()
    let change: DesktopChange
    let snapshot: [DesktopPlannedChange]
    let title: String
    let detail: String
}

enum DesktopPage: String, CaseIterable, Identifiable {
    case setup = "Set up"
    case themes = "Themes"
    case surfaces = "Desktop surfaces"
    case launcher = "Launcher"
    case workspaces = "Workspaces"
    case companion = "Companion"
    case recovery = "Restore"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .setup: "checklist"
        case .themes: "paintpalette"
        case .surfaces: "macwindow"
        case .launcher: "square.grid.2x2"
        case .workspaces: "rectangle.3.group"
        case .companion: "sparkles"
        case .recovery: "arrow.counterclockwise"
        }
    }

    /// The theme mascot icon for this page; `symbol` stands in when the theme has none.
    var sticker: String {
        switch self {
        case .setup: "mascot-settings"
        case .themes: "mascot-subjects"
        case .surfaces: "mascot-home"
        case .launcher: "mascot-search"
        case .workspaces: "mascot-resource_library"
        case .companion: "mascot-classes_groups"
        case .recovery: "mascot-topic_checklist"
        }
    }
}

@MainActor
final class DesktopModel: ObservableObject {
    private var desktopOnly = CommandLine.arguments.contains("--desktop-only")
    func consumeDesktopOnlyLaunch() -> Bool {
        defer { desktopOnly = false }
        return desktopOnly
    }
    @Published var page: DesktopPage = .themes
    @Published var appearance: AppearanceChoice = .system
    @Published private(set) var pack = BuiltInTheme.pack
    @Published private(set) var packDirectory: URL?
    @Published private(set) var savedThemes = [SavedTheme]()
    @Published private(set) var selectedThemeID: UUID?
    @Published private(set) var status: String?
    @Published private(set) var issues = [DesktopIssue]()
    @Published private(set) var guidedRecords = [GuidedSettingRecord]()
    @Published private(set) var outstanding = [DesktopTarget]()
    @Published private(set) var pendingRecovery = [DesktopTarget]()
    @Published var selectedFolder: URL?
    @Published var preview: ManagedPreview?
    @Published var desktopActionsUnlocked = false
    @Published var oneSpaceConfirmed = false
    @Published private(set) var desktopWallpapers = DesktopWallpapers()
    @Published private(set) var desktopWallpaperNote: String?

    let inboxRenewal: InboxRenewalController
    let features: DesktopFeaturesController
    let bundledDirectory: URL?
    private let bundledStickerURLs: [String: URL]
    let isDemo: Bool
    /// Nil when the app runs outside a bundle.
    let version = AppVersion(info: Bundle.main.infoDictionary ?? [:])
    private let root: URL
    private let wallpaper: WallpaperAdapter
    /// Absent in preview mode, which never changes the desktop.
    private let desktopPictures: DesktopWallpaperSwitcher?
    private var watchingDesktops = false
    private let folderIcon = FolderIconAdapter()
    private let guided: GuidedSettingsStore
    private let preferences: PreferenceAdapter
    private var transactions: DesktopTransactionStore?
    private let settingsTarget = DesktopTarget(kind: "appearance", identifier: "theme")
    private var saved = DesktopPreferences()

    static func restoreSettingsOnLaunch(root: URL) {
        WorkspaceSnapshots.shared.launch { bytes in
            let adapter = PreferenceAdapter(url: root.appendingPathComponent("appearance.json"))
            let store = try DesktopTransactionStore(directory: root.appendingPathComponent("Transactions"),
                adapters: ["appearance": adapter, WallpaperAdapter.kind: WallpaperAdapter(mediaDirectory: root.appendingPathComponent("Wallpapers")),
                           FolderIconAdapter.kind: FolderIconAdapter()])
            let target = DesktopTarget(kind: "appearance", identifier: "theme")
            guard try store.apply([DesktopChange(target: target, desired: bytes)]).isEmpty else {
                throw ModelError.preferenceWriteFailed
            }
        }
    }

    init(root: URL, bundledDirectory: URL?, demo: Bool) {
        self.root = root
        self.bundledDirectory = bundledDirectory
        self.isDemo = demo
        inboxRenewal = InboxRenewalController(root: root, demo: demo)
        wallpaper = WallpaperAdapter(mediaDirectory: root.appendingPathComponent("Wallpapers"))
        desktopPictures = demo ? nil : DesktopWallpaperSwitcher(
            storageURL: root.appendingPathComponent("desktop-wallpapers.json"),
            mediaDirectory: root.appendingPathComponent("Wallpapers")
        )
        guided = GuidedSettingsStore(directory: root.appendingPathComponent("Guided"))
        preferences = PreferenceAdapter(url: root.appendingPathComponent("appearance.json"))
        let bundledPack = bundledDirectory.flatMap { try? ThemePack.load(from: $0) }
        let sprite = bundledDirectory.flatMap { directory in try? bundledPack?.assetURL("mascot", in: directory) }
        let stickers = Self.stickerURLs(in: bundledPack, directory: bundledDirectory)
        bundledStickerURLs = stickers
        features = DesktopFeaturesController(
            storageURL: root.appendingPathComponent("features.json"),
            spriteURL: sprite,
            demoMode: demo,
            stickerURLs: stickers,
            renewal: inboxRenewal.isConfigured ? inboxRenewal.indicator : nil
        )
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            transactions = try DesktopTransactionStore(
                directory: root.appendingPathComponent("Transactions"),
                adapters: ["appearance": preferences, WallpaperAdapter.kind: wallpaper, FolderIconAdapter.kind: folderIcon]
            )
            try reloadPreferences()
            refreshThemeLibrary()
            refreshRecords()
        } catch {
            status = error.localizedDescription
        }
        features.onOpenManager = { [weak self] in self?.showManager(.themes) }
        if inboxRenewal.isConfigured {
            inboxRenewal.indicator.configure(
                bell: inboxRenewal.bell,
                probe: { [weak self] in self?.inboxRenewal.probe() },
                check: { [weak self] in self?.inboxRenewal.checkNow() },
                openCompanion: { [weak self] in self?.showManager(.companion) }
            )
        }
        features.onModeAppearance = { [weak self] appearance in
            switch appearance {
            case .unchanged: break
            case .system: self?.setAppearance(.system)
            case .light: self?.setAppearance(.light)
            case .dark: self?.setAppearance(.dark)
            }
        }
        features.onAgendaChange = { [weak self] snapshot in
            guard let self, !self.isDemo else { return }
            if (try? AgendaBridge.publish(snapshot)) == true {
                WidgetCenter.shared.reloadTimelines(ofKind: AgendaBridge.kind)
                WidgetCenter.shared.reloadTimelines(ofKind: AgendaBridge.nextLessonKind)
            }
        }
        desktopPictures?.onChange = { [weak self] in self?.refreshDesktopWallpapers() }
        refreshDesktopWallpapers()
        if !demo {
            DesktopHealthMonitor.start(repair: { [weak features] in features?.repairIfNeeded(on: $0) == true },
                                       dockEnabled: { [weak features] in features?.dockVisible == true }) { [weak features] in features?.topBarVisible == true }
        }
        // A copy with nothing turned on opens where everything can be turned on.
        if setupState.on.isEmpty { page = .setup }
    }

    var setupState: DesktopSetup.State {
        var on = Set<DesktopSetup.Feature>()
        if features.dockVisible { on.insert(.dock) }
        if features.topBarVisible { on.insert(.topBar) }
        if features.agendaVisible && features.lessonNudges { on.insert(.lessons) }
        if desktopWallpapers.enabled { on.insert(.wallpapers) }
        return DesktopSetup.State(on: on,
                                  hasPicture: DesktopWallpapers.numbers.contains { desktopWallpapers.picture(for: $0) != nil },
                                  hasThemedWallpaper: hasWallpaperChanges)
    }

    /// Turns on what the user ticked. The page asks for confirmation first, so this does not need
    /// the desktop controls to be unlocked.
    func setUpDesktop(_ setup: DesktopSetup) {
        perform {
            guard !isDemo else { throw ModelError.previewOnly }
            let changes = setup.changes(from: setupState)
            features.turnOn(dock: changes.contains(.dock), topBar: changes.contains(.topBar),
                            lessons: changes.contains(.lessons))
            var problem: String?
            if changes.contains(.wallpapers), let desktopPictures {
                do {
                    try desktopPictures.setEnabled(true)
                    openedDesktop(features.currentDesktop)
                    refreshDesktopWallpapers()
                } catch {
                    problem = error.localizedDescription
                }
            }
            // Report what is on now, because one feature can fail after another has started.
            let turnedOn = changes.filter(setupState.on.contains)
            let result = turnedOn.isEmpty ? "Nothing was turned on." :
                "Turned on: " + turnedOn.map(\.title).joined(separator: ", ") + "."
            status = [result, problem].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Keeps the published copy current and watches desktop changes only while a picture may need changing.
    private func refreshDesktopWallpapers() {
        guard let desktopPictures else { return }
        if desktopWallpapers != desktopPictures.settings { desktopWallpapers = desktopPictures.settings }
        if desktopWallpaperNote != desktopPictures.note { desktopWallpaperNote = desktopPictures.note }
        let needed = desktopWallpapers.enabled || desktopWallpapers.hasChanges
        guard needed != watchingDesktops else { return }
        watchingDesktops = needed
        if needed {
            features.watchDesktops { [weak self] desktop in self?.openedDesktop(desktop) }
        } else {
            features.stopWatchingDesktops()
        }
    }

    private func openedDesktop(_ desktop: Int?) {
        desktopPictures?.visit(desktop)
        features.desktopPictureChanged()
    }

    func setDesktopWallpapers(_ enabled: Bool) {
        perform {
            guard let desktopPictures, desktopActionsUnlocked else { throw ModelError.desktopControlsLocked }
            if enabled, hasWallpaperChanges { throw ModelError.themedWallpaperApplied }
            try desktopPictures.setEnabled(enabled)
            openedDesktop(features.currentDesktop)
        }
    }

    func chooseDesktopPicture(_ desktop: Int) {
        // While the pictures are off, choosing one only saves it. No desktop changes until they are on.
        guard let desktopPictures, desktopActionsUnlocked || !desktopWallpapers.enabled,
              let url = choosePicture() else { return }
        perform {
            try desktopPictures.choose(imageAt: url, for: desktop)
            openedDesktop(features.currentDesktop)
        }
    }

    func removeDesktopPicture(_ desktop: Int) {
        perform {
            guard let desktopPictures, desktopActionsUnlocked || !desktopWallpapers.enabled else {
                throw ModelError.desktopControlsLocked
            }
            try desktopPictures.removePicture(for: desktop)
            openedDesktop(features.currentDesktop)
        }
    }

    /// Set by the window scene so the top bar and menu bar item can reopen a closed manager window.
    var openManagerWindow: (() -> Void)?

    private func showManager(_ page: DesktopPage) {
        self.page = page
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "A-Worthy Desktop" }),
           window.isVisible || window.isMiniaturized {
            window.makeKeyAndOrderFront(nil)
        } else if let open = openManagerWindow {
            open()
        } else if let url = URL(string: page == .themes ? "aworthydesktop://themes" : "aworthydesktop://companion") {
            // Opening our own window via its URL keeps the requested page during early startup.
            NSWorkspace.shared.open(url)
        }
    }

    func clearStatus() { status = nil }

    func style(for scheme: ColorScheme) -> ThemeStyle {
        let mode = appearance.resolve(scheme)
        return ThemeStyle(palette: pack.palette(for: mode), appearance: mode)
    }

    func refreshFeaturePalette(_ scheme: ColorScheme) {
        let style = style(for: scheme)
        features.setPalette(accent: style.appKitColor("accent"), surface: style.appKitColor("bg-card"),
                            foreground: style.appKitColor("text"), dark: style.appearance == .dark,
                            accentInk: style.appKitColor("accent-ink"))
        features.setThemeIcon(resource("launcher-icon") ?? resource("brand-mark"))
        features.setBrandArtwork(mark: resource("logo-mark"), watermark: resource("logo-watermark"))
        let activeStickers = Self.stickerURLs(in: pack, directory: packDirectory)
        features.setStickerURLs(bundledStickerURLs.merging(activeStickers) { _, active in active })
    }

    private static func stickerURLs(in pack: ThemePack?, directory: URL?) -> [String: URL] {
        guard let pack, let directory else { return [:] }
        return pack.assets.keys.filter { $0.hasPrefix("sticker-") }.reduce(into: [:]) { urls, key in
            urls[key] = try? pack.assetURL(key, in: directory)
        }
    }

    func resource(_ name: String) -> URL? {
        guard let packDirectory else { return nil }
        return try? pack.assetURL(name, in: packDirectory)
    }

    func setAppearance(_ choice: AppearanceChoice) {
        var updated = saved
        updated.appearance = choice
        perform { try savePreferences(updated) }
    }

    func useTheme(_ id: UUID?) {
        var updated = saved
        updated.importedTheme = id
        perform { try savePreferences(updated) }
    }

    func importTheme() {
        guard let source = chooseDirectory(prompt: "Import", message: "Choose a folder containing a theme.json manifest.") else {
            return
        }
        perform {
            let candidate = try ThemePack.load(from: source)
            defer { refreshThemeLibrary() }
            let id = UUID()
            let destination = importedDirectory(for: id)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            var canRemoveStaging = true
            do {
                try JSONEncoder().encode(candidate).write(to: destination.appendingPathComponent("theme.json"),
                                                           options: .atomic)
                for (key, relativePath) in candidate.assets {
                    guard let asset = try candidate.assetURL(key, in: source) else { continue }
                    let output = destination.appendingPathComponent(relativePath)
                    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    if !FileManager.default.fileExists(atPath: output.path) {
                        try FileManager.default.copyItem(at: asset, to: output)
                    }
                }
                _ = try ThemePack.load(from: destination)
                var updated = saved
                updated.importedTheme = id
                canRemoveStaging = false
                try savePreferences(updated)
            } catch {
                // A persisted transaction may reference the pack after the apply begins.
                if canRemoveStaging {
                    try? FileManager.default.removeItem(at: destination)
                }
                throw error
            }
        }
    }

    func chooseFolder() {
        selectedFolder = chooseDirectory(prompt: "Choose Folder", message: "Choose a writable local folder with its default icon.")
    }

    func previewWallpaper(_ scheme: ColorScheme) {
        perform {
            guard desktopActionsUnlocked, oneSpaceConfirmed, !isDemo else { throw ModelError.desktopConfirmation }
            guard !desktopWallpapers.enabled, !desktopWallpapers.hasChanges else { throw ModelError.desktopPicturesInUse }
            try wallpaper.confirmSingleDesktopSpace()
            let mode = appearance.resolve(scheme)
            guard let image = resource("wallpaper-" + mode.rawValue) else { throw ModelError.missingAsset }
            let change = try wallpaper.makeChange(imageAt: image)
            try review(change, title: "Apply wallpaper?",
                       detail: "Apply the " + mode.rawValue + " wallpaper to the active desktop. The current static wallpaper is backed up before any change.")
        }
    }

    func previewFolder(_ scheme: ColorScheme) {
        perform {
            guard desktopActionsUnlocked, !isDemo else { throw ModelError.desktopConfirmation }
            guard let selectedFolder else { throw ModelError.missingFolder }
            let mode = appearance.resolve(scheme)
            guard let image = resource("folder-" + mode.rawValue) else { throw ModelError.missingAsset }
            let change = try folderIcon.makeChange(folder: selectedFolder, imageAt: image)
            try review(change, title: "Change folder icon?",
                       detail: "Apply the " + mode.rawValue + " icon to “" + selectedFolder.lastPathComponent + "”. The original icon state is saved first.")
        }
    }

    func apply(_ item: ManagedPreview) {
        preview = nil
        perform {
            guard desktopActionsUnlocked, !isDemo else { throw ModelError.desktopConfirmation }
            let store = try transactionStore()
            let failures = try store.apply([item.change], reviewing: item.snapshot)
            issues = failures
            status = failures.isEmpty ? "Applied and verified." : failures.map(\.message).joined(separator: "\n")
        }
    }

    func restoreOriginals() {
        perform {
            if hasWallpaperChanges, desktopActionsUnlocked, oneSpaceConfirmed {
                try? wallpaper.confirmSingleDesktopSpace()
            }
            guard !hasManagedDesktopChanges || (desktopActionsUnlocked && !isDemo) else {
                throw ModelError.desktopConfirmation
            }
            issues = try transactionStore().restoreOriginals()
            try reloadPreferences()
            try features.restoreOriginals()
            if let desktopPictures {
                try desktopPictures.setEnabled(false)
                openedDesktop(features.currentDesktop)
            }
            try updateWidget()
            let guidedRestores = guidedRecords.filter { $0.stage != .restored }
            if issues.isEmpty, !desktopWallpapers.awaitingReturn.isEmpty {
                status = "App-managed appearance restored. Each remaining desktop gets its earlier picture back when you next open it."
            } else if issues.isEmpty {
                status = guidedRestores.isEmpty ? "Original appearance restored." :
                    "App-managed appearance restored. Finish the guided steps below."
            } else {
                status = "Some targets still need attention. Your backups are available."
            }
        }
    }

    func saveGuided(_ setting: GuidedSetting, observed: String, desired: String) {
        perform {
            guard desktopActionsUnlocked, !isDemo else { throw ModelError.desktopConfirmation }
            try guided.saveBaseline(for: setting, observed: observed, desired: desired)
            status = "Baseline saved. Make the change in System Settings, then confirm the observed value here."
        }
    }

    func verifyGuided(_ setting: GuidedSetting, observed: String, restore: Bool) {
        perform {
            if restore { try guided.verifyRestored(for: setting, observed: observed) }
            else { try guided.verifyApplied(for: setting, observed: observed) }
            status = restore ? "Original setting confirmed." : "Guided change confirmed."
        }
    }

    func openSettings() { perform { try guided.openSystemSettings() } }
    var hasManagedDesktopChanges: Bool {
        desktopWallpapers.enabled || desktopWallpapers.hasChanges ||
            (outstanding + pendingRecovery).contains { $0.kind == WallpaperAdapter.kind || $0.kind == FolderIconAdapter.kind }
    }

    var hasWallpaperChanges: Bool {
        (outstanding + pendingRecovery).contains { $0.kind == WallpaperAdapter.kind }
    }

    func title(for target: DesktopTarget) -> String {
        switch target.kind {
        case WallpaperAdapter.kind: "Wallpaper"
        case FolderIconAdapter.kind: "Folder icon"
        default: "Theme and appearance"
        }
    }

    private func transactionStore() throws -> DesktopTransactionStore {
        guard let transactions else { throw ModelError.storageUnavailable }
        return transactions
    }

    private func review(_ change: DesktopChange, title: String, detail: String) throws {
        let plan = try transactionStore().plan([change])
        guard !plan.isEmpty else {
            status = "This surface already has the selected appearance."
            return
        }
        preview = ManagedPreview(change: change, snapshot: plan, title: title, detail: detail)
    }

    private var themeLibraryDirectory: URL { root.appendingPathComponent("Themes", isDirectory: true) }

    private func importedDirectory(for id: UUID) -> URL {
        themeLibraryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func refreshThemeLibrary() {
        let directories = (try? FileManager.default.contentsOfDirectory(
            at: themeLibraryDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        savedThemes = directories.compactMap { directory in
            guard let id = UUID(uuidString: directory.lastPathComponent),
                  let theme = try? ThemePack.load(from: directory) else { return nil }
            return SavedTheme(id: id, name: theme.name)
        }
        .sorted { $0.name == $1.name ? $0.id.uuidString < $1.id.uuidString : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func reloadPreferences() throws {
        let bytes = try preferences.capture(settingsTarget)
        saved = try bytes.map { try JSONDecoder().decode(DesktopPreferences.self, from: $0) } ?? DesktopPreferences()
        appearance = saved.appearance
        selectedThemeID = nil
        let candidates = [saved.importedTheme.map(importedDirectory), bundledDirectory].compactMap { $0 }
        for location in candidates {
            if let loaded = try? ThemePack.load(from: location) {
                pack = loaded
                packDirectory = location
                if location != bundledDirectory { selectedThemeID = saved.importedTheme }
                return
            }
        }
        pack = BuiltInTheme.pack
        packDirectory = nil
    }

    private func savePreferences(_ updated: DesktopPreferences) throws {
        if !isDemo { WorkspaceSnapshots.shared.checkpoint("Before changing appearance") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        issues = try transactionStore().apply([
            DesktopChange(target: settingsTarget, desired: try encoder.encode(updated))
        ])
        try reloadPreferences()
        guard issues.isEmpty else { throw ModelError.preferenceWriteFailed }
        try updateWidget()
    }

    private func updateWidget() throws {
        if !isDemo, try WidgetThemeBridge.publish(WidgetTheme(pack: pack, appearance: appearance)) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetThemeBridge.kind)
        }
    }

    private func refreshRecords() {
        outstanding = transactions?.outstandingTargets ?? []
        pendingRecovery = transactions?.pendingRecoveryTargets ?? []
        do { guidedRecords = try guided.records() }
        catch { status = error.localizedDescription }
    }

    private func perform(_ action: () throws -> Void) {
        status = nil
        defer { refreshRecords() }
        do { try action() }
        catch { status = error.localizedDescription }
    }

    private func choosePicture() -> URL? {
        guard !isDemo else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.prompt = "Choose Picture"
        panel.message = "Choose a still PNG, JPEG or HEIC picture."
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func chooseDirectory(prompt: String, message: String) -> URL? {
        guard !isDemo else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private enum ModelError: LocalizedError {
    case desktopConfirmation, missingAsset, missingFolder, storageUnavailable, preferenceWriteFailed
    case desktopControlsLocked, themedWallpaperApplied, desktopPicturesInUse, previewOnly

    var errorDescription: String? {
        switch self {
        case .desktopConfirmation: "Enable desktop changes and confirm you are using a single Space when working with wallpaper."
        case .missingAsset: "The selected theme doesn’t contain an asset for this appearance."
        case .missingFolder: "Choose a folder first."
        case .storageUnavailable: "The local transaction store is unavailable."
        case .preferenceWriteFailed: "The appearance could not be saved. Review the recovery record."
        case .previewOnly: "Preview mode does not change the desktop."
        case .desktopControlsLocked: "Enable desktop controls before changing desktop pictures."
        case .themedWallpaperApplied: "Restore the themed wallpaper first. It was applied to every desktop."
        case .desktopPicturesInUse: "Turn off A picture for each desktop first, and open each desktop once so its earlier picture returns."
        }
    }
}
