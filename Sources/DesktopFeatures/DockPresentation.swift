import AppKit
import Combine
import DesktopCore
import SwiftUI
import UniformTypeIdentifiers

/// The apps, folders and running apps shown in the A-Worthy dock, kept current from the macOS Dock's
/// pinned items and NSWorkspace launch and quit notifications.
@MainActor
final class DockModel: ObservableObject {
    let workspaces = WorkspacePreferences()
    let inbox = InboxPresentation()
    lazy var savedMaterials = Self.savedClassFolder(at: URL.applicationSupportDirectory.appending(path: "A-Worthy Desktop/lesson.json"))
    var workspaceApps: [WorkspaceTool: DockLayout.PinnedApp] = [:]
    var workspaceArtwork: [URL: NSImage] = [:]
    var runningIDs = Set<String>()
    @Published var moreOpen = false
    private var layoutChanges: AnyCancellable?

    @Published private(set) var pinned: [DockLayout.Entry] = []
    @Published private(set) var extras: [DockLayout.Entry] = []
    @Published private(set) var folders: [DockLayout.Pin] = []
    @Published private(set) var frontmost: String?
    /// Unread counts by app bundle identifier.
    @Published private(set) var badges: [String: String] = [:]
    /// Recently used files by app bundle identifier.
    @Published private(set) var recent: [String: [URL]] = [:]
    @Published private(set) var teaching = false
    @Published private(set) var badgesAllowed = DockBadgeReader.isAllowed
    /// A missing permission's warning by app bundle identifier, for the apps whose click lists windows.
    @Published private(set) var warnings: [String: String] = [:]
    /// Apps opened from the dock that have not finished opening yet, whose tiles bounce.
    @Published private(set) var launching: Set<String> = []
    /// Web pages pinned as their own tiles, and their site icons.
    @Published private(set) var webPins: [WebPin] = WebPinStore.load()
    @Published private(set) var webIcons: [URL: NSImage] = [:]
    /// Files that arrived in Downloads since its list was last opened.
    @Published private(set) var newDownloads = 0
    /// When the current lesson started, while teaching.
    @Published private(set) var lessonStart: Date?
    /// The set lesson length in minutes; with none the timer counts up.
    /// The student folder of the lesson being taught, pinned to the dock while teaching.
    @Published private(set) var lessonStudentFolder: URL?
    /// Finds the student folder for the lesson under way, from the calendar.
    var lessonFolderProvider: (() -> URL?)?
    /// Today's calendar events.
    var lessonsProvider: (() -> [AgendaEvent])?
    /// A calendar lesson starting now, offered on the Teach tile.
    @Published private(set) var offeredLesson: AgendaEvent?
    /// The battery percentage when it is low with a lesson near.
    @Published private(set) var lowBattery: Int?
    /// This month's minutes per student, from the lesson log.
    @Published private(set) var monthHours: [(student: String, minutes: Int)] = []
    private var dismissedOffers: Set<String> = []
    private var cueTimer: Timer?
    private let shortcut = GlobalHotkey(identifier: 2)
    @Published private(set) var shortcutWorks = false
    /// Names show only while the pointer is over an icon, unless this is on.
    @Published private(set) var alwaysShowNames = UserDefaults.standard.bool(forKey: "DockAlwaysShowNames")

    func toggleAlwaysShowNames() {
        alwaysShowNames.toggle()
        UserDefaults.standard.set(alwaysShowNames, forKey: "DockAlwaysShowNames")
    }

    /// Chat, AI and A-Worthy apps each fold into one tile, unless turned off.
    @Published private(set) var stacksOn = !UserDefaults.standard.bool(forKey: "DockStacksOff")

    func toggleStacks() {
        stacksOn.toggle()
        UserDefaults.standard.set(!stacksOn, forKey: "DockStacksOff")
    }

    /// The pinned apps as dock tiles, with stacks folded in.
    var pinnedGroups: [DockLayout.Group] {
        stacksOn ? DockLayout.grouped(pinned) : pinned.map(DockLayout.Group.single)
    }

    private var stackIcons: [String: NSImage] = [:]

    /// Up to four member icons in a two-by-two grid on a soft rounded tile, like a folder on iPhone.
    func stackIcon(_ members: [DockLayout.Entry]) -> NSImage {
        let key = members.map(\.id).joined(separator: "|")
        if let done = stackIcons[key] { return done }
        let side: CGFloat = 256
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let tile = NSRect(x: 18, y: 10, width: side - 36, height: side - 36)
            let shape = NSBezierPath(roundedRect: tile, xRadius: 48, yRadius: 48)
            NSColor.white.withAlphaComponent(0.85).setFill()
            shape.fill()
            NSColor(calibratedRed: 0.13, green: 0.17, blue: 0.27, alpha: 0.35).setStroke()
            shape.lineWidth = 4
            shape.stroke()
            let cell = (tile.width - 30) / 2
            for (index, member) in members.prefix(4).enumerated() {
                let x = tile.minX + 10 + CGFloat(index % 2) * (cell + 10)
                let y = tile.minY + 10 + CGFloat(index / 2) * (cell + 10)
                self.icon(for: member).draw(in: NSRect(x: x, y: y, width: cell, height: cell))
            }
            return true
        }
        stackIcons[key] = image
        return image
    }

    /// The stack whose apps are popped up above it, if any.
    @Published var openStack: String?

    /// The members' unread counts added up, or the first that is not a number.
    func stackBadge(_ members: [DockLayout.Entry]) -> String? {
        let badges = members.compactMap(badge(for:))
        guard !badges.isEmpty else { return nil }
        let numbers = badges.compactMap(Int.init)
        return numbers.count == badges.count ? String(numbers.reduce(0, +)) : badges[0]
    }
    @Published private(set) var lessonMinutes: Int? = {
        let saved = UserDefaults.standard.integer(forKey: "DockLessonMinutes")
        return saved > 0 ? saved : nil
    }()

    private var pinnedApps: [DockLayout.PinnedApp] = []
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var badgeTimer: Timer?
    private var downloadScan: Task<Void, Never>?
    private var recentTimer: Timer?
    private var chimeTimer: Timer?
    private lazy var recentIndex = RecentDocumentsIndex { [weak self] in self?.recent = $0 }
    /// The apps teaching mode hid, shown again when it ends.
    private var hiddenForTeaching: [String] = []
    private static let teachingFolderKey = "DockTeachingFolder"
    private var icons: [String: NSImage] = [:]
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "sg.aworthy.desktop"

    func start() {
        guard observers.isEmpty else { return }
        layoutChanges = workspaces.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            if moreOpen { moreOpen = false }
            if openStack != nil { openStack = nil }
            objectWillChange.send()
        }
        workspaces.start()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let dockRestarted = name == NSWorkspace.didLaunchApplicationNotification
                    && app?.bundleIdentifier == "com.apple.dock"
                let launched = name == NSWorkspace.didLaunchApplicationNotification ? app?.bundleIdentifier : nil
                let quitBrowser = name == NSWorkspace.didTerminateApplicationNotification
                    ? app?.bundleIdentifier.flatMap { AppWindows.browsers.contains($0) ? $0 : nil } : nil
                MainActor.assumeIsolated {
                    // The macOS Dock restarts after its pinned items change; read them again then.
                    if dockRestarted { self?.refreshPins() } else { self?.refreshRunning() }
                    // A browser that quit leaves its windows to be offered when it is next opened.
                    if let quitBrowser { BrowserSessions.promote(quitBrowser) }
                    if let launched { self?.launching.remove(launched) }
                }
            })
        }
        // Pinned items change rarely; pick up edits made in the macOS Dock now and then.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPins() }
        }
        badgeTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBadges() }
        }
        recentTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recentIndex.refresh()
                BrowserSessions.snapshot()
            }
        }
        // After a restart, the browsers' windows from before are the ones to offer.
        for id in AppWindows.browsers where AppWindows.running(id) == nil { BrowserSessions.promote(id) }
        cueTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLessonCues() }
        }
        shortcutWorks = (try? shortcut.register(keyCode: TeachingShortcut.keyCode, modifiers: TeachingShortcut.modifiers,
                                                label: TeachingShortcut.label) { [weak self] in self?.toggleTeaching() }) != nil
        DownloadsWatch.begin()
        loadWebIcons()
        refreshPins()
        refreshBadges()
        recentIndex.refresh()
        refreshLessonCues()
        refreshMonthHours()
    }

    /// The lesson offer and the low battery warning, from the calendar and the battery.
    func refreshLessonCues() {
        let events = lessonsProvider?() ?? [], now = Date()
        let offer = teaching ? nil : TeachingPrompt.offer(events: events, now: now, dismissed: dismissedOffers)
        if offer != offeredLesson { offeredLesson = offer }
        let battery = PowerSource.battery()
        let low = BatteryNudge.warns(percent: battery.percent, charging: battery.charging, events: events, now: now)
            ? battery.percent : nil
        if low != lowBattery { lowBattery = low }
    }

    func dismissOffer() {
        if let offeredLesson { dismissedOffers.insert(offeredLesson.occurrenceKey) }
        offeredLesson = nil
    }

    private func refreshMonthHours() {
        let month = String(LessonLog.row(start: Date(), end: Date(), student: nil, folder: nil).prefix(7))
        let csv = (try? String(contentsOf: Self.lessonLogURL, encoding: .utf8)) ?? ""
        monthHours = LessonLog.monthlyMinutes(csv: csv, month: month)
    }

    func stop() {
        layoutChanges = nil
        workspaces.stop()
        moreOpen = false
        inbox.hide()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        timer?.invalidate()
        timer = nil
        badgeTimer?.invalidate()
        badgeTimer = nil
        downloadScan?.cancel()
        downloadScan = nil
        recentTimer?.invalidate()
        recentTimer = nil
        recentIndex.stop()
        if teaching { toggleTeaching() }
        chimeTimer?.invalidate()
        chimeTimer = nil
        cueTimer?.invalidate()
        cueTimer = nil
        shortcut.unregister()
    }

    private func refreshBadges() {
        let allowed = DockBadgeReader.isAllowed
        if allowed != badgesAllowed { badgesAllowed = allowed }
        let now = DockBadgeReader.badges()
        if now != badges { badges = now }
        var found: [String: String] = [:]
        for id in FinderStack.windowListingApps where AppWindows.running(id) != nil {
            found[id] = Permissions.tileWarning(for: id)
        }
        if found != warnings { warnings = found }
        // Directory enumeration can wait on macOS file access. Keep menu clicks
        // responsive and let a slow scan finish before starting another one.
        guard downloadScan == nil else { return }
        downloadScan = Task { [weak self] in
            let count = await Task.detached(priority: .utility) { DownloadsWatch.newCount() }.value
            guard let self, !Task.isCancelled else { return }
            downloadScan = nil
            if count != newDownloads { newDownloads = count }
        }
    }

    func refreshPins() {
        let apps = DockLayout.pins(fromDockTiles: SystemDock.tiles("persistent-apps"), kind: .application)
        pinnedApps = apps.map { pin in
            let info = Bundle(url: pin.url)?.infoDictionary ?? [:]
            let target = info["AWorthyTargetBundleIdentifier"] as? String ?? Bundle(url: pin.url)?.bundleIdentifier
            return DockLayout.PinnedApp(pin: pin, targetBundleID: target, action: info["AWorthyShortcutAction"] as? String)
        }
        refreshWorkspaceApps(pinnedApps)
        folders = DockLayout.pins(fromDockTiles: SystemDock.tiles("persistent-others"), kind: .folder)
        refreshRunning()
    }

    func refreshRunning() {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                app.bundleIdentifier.map { DockLayout.Running(bundleID: $0, name: app.localizedName ?? $0, url: app.bundleURL) }
            }
        runningIDs = Set(running.map(\.bundleID))
        let layout = DockLayout.entries(pinned: pinnedApps, running: running, hidden: [ownBundleID])
        // While teaching, the dock shows only the lesson apps and the Bin.
        let shown = { (entry: DockLayout.Entry) in
            !self.teaching || self.isBin(entry) || TeachingMode.keepsVisible(self.bundleID(for: entry), own: self.ownBundleID)
        }
        let newPinned = layout.pinned.filter(shown), newExtras = layout.extras.filter(shown)
        if newPinned != pinned { pinned = newPinned }
        if newExtras != extras { extras = newExtras }
        frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    // MARK: Icons and names

    func icon(for entry: DockLayout.Entry) -> NSImage {
        if let sticker = DockStickers.shared[entry.caption] { return sticker }
        switch entry {
        case .pinned(let app, _):
            let image = icon(at: app.pin.url)
            return DockLayout.hasBuiltInCaption(bundleID: Bundle(url: app.pin.url)?.bundleIdentifier)
                ? Self.withoutCaption(image, key: app.pin.url.path) : image
        case .running(let app): return app.url.map(icon(at:)) ?? NSImage()
        }
    }

    // Asking Icon Services for the Downloads folder can block More while macOS
    // waits for file access. The theme already contains the same sticker.
    private(set) lazy var downloadsArtwork: NSImage = {
        if let sticker = DockStickers.shared["Downloads"] { return sticker }
        guard let url = Bundle.main.resourceURL?.appending(path: "Theme/assets/preview-icon-downloads.png"),
              let image = NSImage(contentsOf: url) else { return NSWorkspace.shared.icon(for: UTType.folder) }
        return Self.withoutCaption(image, key: url.path)
    }()

    func icon(for folder: DockLayout.Pin) -> NSImage {
        if DownloadsWatch.isDownloads(folder.url) { return downloadsArtwork }
        let image = icon(at: folder.url)
        return hasCustomIcon(folder) ? Self.withoutCaption(image, key: folder.url.path) : image
    }

    private static var cropped: [String: NSImage] = [:]

    /// The A-Worthy icon artwork with its printed caption cut off, so the dock can print every caption the
    /// same way. The artwork sits in the top middle of the tile and the caption bar below it.
    private static func withoutCaption(_ image: NSImage, key: String) -> NSImage {
        if let done = cropped[key] { return done }
        var rect = NSRect(origin: .zero, size: NSSize(width: 512, height: 512))
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return image }
        let side = CGFloat(cg.width)
        let crop = CGRect(x: side * 0.215, y: side * 0.016, width: side * 0.57, height: side * 0.57)
        guard let part = cg.cropping(to: crop) else { return image }
        let result = NSImage(cgImage: part, size: NSSize(width: crop.width, height: crop.height))
        cropped[key] = result
        return result
    }

    /// Compare other folder icons with the standard artwork before cropping their captions.
    private func hasCustomIcon(_ folder: DockLayout.Pin) -> Bool {
        let standard = [NSWorkspace.shared.icon(for: UTType.folder),
                        NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app/Contents/Resources")]
        let mine = Self.thumbnail(icon(at: folder.url))
        return mine != nil && !standard.contains { Self.thumbnail($0) == mine }
    }

    private static func thumbnail(_ image: NSImage) -> Data? {
        let size = NSSize(width: 16, height: 16)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * 16) }
    }

    func icon(at url: URL) -> NSImage {
        if let cached = icons[url.path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        icons[url.path] = image
        return image
    }

    func name(for entry: DockLayout.Entry) -> String {
        switch entry {
        case .pinned(let app, _): DockLayout.label(for: app.pin.name)
        case .running(let app): app.name
        }
    }

    /// The caption the dock prints under every icon, in Nunito.
    func caption(for entry: DockLayout.Entry) -> String {
        switch entry {
        case .pinned(let app, _): DockLayout.label(for: app.pin.name)
        case .running(let app): DockLayout.label(for: app.name)
        }
    }

    func isRunning(_ entry: DockLayout.Entry) -> Bool {
        switch entry {
        case .pinned(_, let running): running
        case .running: true
        }
    }

    /// The real app behind an entry, for badges and recent files.
    func bundleID(for entry: DockLayout.Entry) -> String? {
        switch entry {
        case .pinned(let app, _): app.action == nil ? app.targetBundleID : nil
        case .running(let app): app.bundleID
        }
    }

    func badge(for entry: DockLayout.Entry) -> String? {
        teaching || DesktopPrivacy.active ? nil : bundleID(for: entry).flatMap { badges[$0] }
    }

    func warning(for entry: DockLayout.Entry) -> String? {
        bundleID(for: entry).flatMap { warnings[$0] }
    }

    /// A browser's windows from before it last quit, when they can be reopened.
    func savedWindows(for entry: DockLayout.Entry) -> String? {
        guard let id = bundleID(for: entry), AppWindows.browsers.contains(id) else { return nil }
        let saved = BrowserSessions.last(id)
        return saved.isEmpty ? nil : BrowserSessions.reopenTitle(saved)
    }

    func reopenSavedWindows(for entry: DockLayout.Entry) {
        bundleID(for: entry).map(BrowserSessions.reopen)
    }

    func recentFiles(for entry: DockLayout.Entry) -> [URL] {
        DesktopPrivacy.active ? [] : (bundleID(for: entry).flatMap { recent[$0] } ?? [])
    }

    func showUnreadCounts() {
        DockBadgeReader.requestAccess()
    }

    // MARK: Teaching mode

    var teachingFolder: URL? {
        UserDefaults.standard.string(forKey: Self.teachingFolderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// On: hides every app except the lesson apps and opens the teaching folder. Off: shows the hidden apps again.
    private var temporaryLength = false
    func beginLesson(minutes: Int?) {
        guard !teaching else { return }
        if let minutes { temporaryLength = true; lessonMinutes = minutes }
        toggleTeaching()
    }

    func toggleTeaching() {
        DesktopPrivacy.shared.lesson(!teaching)
        if teaching {
            teaching = false
            if temporaryLength {
                temporaryLength = false
                let previous = UserDefaults.standard.integer(forKey: "DockLessonMinutes")
                lessonMinutes = previous > 0 ? previous : nil
            }
            for id in hiddenForTeaching {
                NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.unhide() }
            }
            hiddenForTeaching = []
            if let start = lessonStart { logLesson(start: start, end: Date()) }
            lessonStart = nil
            lessonStudentFolder = nil
            scheduleChime()
            refreshMonthHours()
        } else {
            dismissOffer()
            let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            hiddenForTeaching = TeachingMode.appsToHide(
                running: apps.compactMap { app in app.bundleIdentifier.map { ($0, app.isHidden) } }, own: ownBundleID)
            for app in apps where app.bundleIdentifier.map(hiddenForTeaching.contains) == true { app.hide() }
            teaching = true
            lessonStart = Date()
            lessonStudentFolder = lessonFolderProvider?()
            openLessonApps()
            scheduleChime()
            if !DesktopPrivacy.active, let folder = lessonStudentFolder ?? materialsFolder, FileManager.default.fileExists(atPath: folder.path) {
                NSWorkspace.shared.open(folder)
            }
        }
        refreshRunning()
        refreshLessonCues()
    }

    /// The lesson timer's caption and phase at a moment.
    func lessonCaption(at now: Date) -> (text: String, phase: LessonTimer.Phase) {
        LessonTimer.caption(elapsed: now.timeIntervalSince(lessonStart ?? now), length: lessonMinutes.map { TimeInterval($0 * 60) })
    }

    func setLessonLength(_ minutes: Int?) {
        temporaryLength = false
        lessonMinutes = minutes
        UserDefaults.standard.set(minutes ?? 0, forKey: "DockLessonMinutes")
        scheduleChime()
    }

    func restartLessonTimer() {
        if teaching { lessonStart = Date() }
        scheduleChime()
    }

    /// A soft chime when the set lesson length is reached.
    private func scheduleChime() {
        chimeTimer?.invalidate()
        chimeTimer = nil
        guard teaching, let start = lessonStart,
              let delay = LessonTimer.chimeDelay(elapsed: Date().timeIntervalSince(start),
                                                 length: lessonMinutes.map { TimeInterval($0 * 60) }) else { return }
        chimeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { NSSound(named: "Glass")?.play() }
        }
    }

    /// Opens the LMS and the whiteboard if they are not running yet.
    private func openLessonApps() {
        for id in TeachingMode.lessonApps.sorted()
        where NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    // MARK: Lesson log

    static var lessonLogURL: URL {
        URL.applicationSupportDirectory.appending(path: "A-Worthy Desktop/Lesson Log.csv")
    }

    /// Adds the lesson to the log; slips shorter than a minute are left out.
    private func logLesson(start: Date, end: Date) {
        guard end.timeIntervalSince(start) >= 60 else { return }
        let url = Self.lessonLogURL, manager = FileManager.default
        let row = LessonLog.row(start: start, end: end, student: lessonStudentFolder?.lastPathComponent,
                                folder: teachingFolder?.lastPathComponent) + "\n"
        do {
            if !manager.fileExists(atPath: url.path) {
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data((LessonLog.header + "\n").utf8).write(to: url, options: .atomic)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(row.utf8))
        } catch {
            NSSound.beep()
        }
    }

    func openLessonLog() {
        let url = Self.lessonLogURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    var hasLessonLog: Bool { FileManager.default.fileExists(atPath: Self.lessonLogURL.path) }

    /// Lets the user pick the folder teaching mode opens.
    func chooseTeachingFolder() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = materialsFolder ?? URL.documentsDirectory
        panel.prompt = "Use for Teaching"
        panel.message = "Choose the folder to open when teaching mode starts."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(url.path, forKey: Self.teachingFolderKey)
            self?.objectWillChange.send()
        }
    }

    // MARK: Actions

    private func runningApp(for entry: DockLayout.Entry) -> NSRunningApplication? {
        let id: String? = switch entry {
        case .pinned(let app, _): app.action == nil ? app.targetBundleID : nil
        case .running(let app): app.bundleID
        }
        return id.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
    }

    /// The app a pinned shortcut stands for, used to open dropped files and to show in Finder.
    private func applicationURL(for entry: DockLayout.Entry) -> URL? {
        switch entry {
        case .pinned(let app, _):
            app.targetBundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } ?? app.pin.url
        case .running(let app): app.url
        }
    }

    /// Brings a running app forward, otherwise opens it, as clicking the macOS Dock does.
    private var askedForAccess = false

    /// Clicking a tile: Finder, Safari and Chrome list their open windows, like a stack, and so does any
    /// other app with two or more windows open on this desktop. Anything else opens.
    func click(_ entry: DockLayout.Entry) {
        guard !DesktopPrivacy.active else { return open(entry) }
        guard let id = bundleID(for: entry), let app = applicationURL(for: entry) else { return open(entry) }
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) ?? app
        let listing = FinderStack.windowListingApps.contains(id)
        // Listing windows needs Accessibility; ask macOS once, which adds this app to the list in Settings.
        if listing, !DockBadgeReader.isAllowed, !askedForAccess {
            askedForAccess = true
            DockBadgeReader.requestAccess()
        }
        if id == FinderStack.bundleID { return FolderStackPopup.showFinder() }
        if AppWindows.browsers.contains(id) {
            let windows = AppWindows.listed(id)
            // A browser with nothing open, nothing to reopen and nothing to fix just opens.
            let worthListing = !windows.isEmpty || !BrowserSessions.last(id).isEmpty
                || (AppWindows.running(id) != nil && warnings[id] != nil)
            return worthListing ? FolderStackPopup.showWindows(of: id, at: appURL, windows: windows) : open(entry)
        }
        guard runningApp(for: entry) != nil, DockBadgeReader.isAllowed else { return open(entry) }
        let windows = AppWindows.listed(id)
        windows.count >= 2 ? FolderStackPopup.showWindows(of: id, at: appURL, windows: windows) : open(entry)
    }

    func open(_ entry: DockLayout.Entry) {
        if let app = runningApp(for: entry) {
            app.unhide()
            app.activate()
            // An app with no open windows gets a new one, as the Dock would.
            if let url = app.bundleURL { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
            return
        }
        if let id = bundleID(for: entry) { bounce(id) }
        switch entry {
        case .pinned(let app, _): NSWorkspace.shared.openApplication(at: app.pin.url, configuration: .init())
        case .running(let app): app.url.map { NSWorkspace.shared.openApplication(at: $0, configuration: .init()) }
        }
    }

    /// Bounces the app's tile until it has opened, or for 15 seconds at most.
    private func bounce(_ bundleID: String) {
        launching.insert(bundleID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.launching.remove(bundleID) }
    }

    func isLaunching(_ entry: DockLayout.Entry) -> Bool {
        bundleID(for: entry).map(launching.contains) ?? false
    }

    // MARK: Web pages

    func openWebPin(_ pin: WebPin) { NSWorkspace.shared.open(pin.url) }

    func addWebPin() {
        guard let pin = WebPinStore.ask() else { return }
        addWebPin(pin)
    }

    /// Pins the page showing in the browser's front window.
    func pinCurrentPage(of entry: DockLayout.Entry) {
        guard let id = bundleID(for: entry), let pin = WebPinStore.currentPage(of: id) else { return }
        addWebPin(pin)
    }

    func canPinCurrentPage(_ entry: DockLayout.Entry) -> Bool {
        bundleID(for: entry).map { AppWindows.browsers.contains($0) && AppWindows.running($0) != nil } ?? false
    }

    private func addWebPin(_ pin: WebPin) {
        guard !webPins.contains(where: { $0.url == pin.url }) else { return }
        webPins.append(pin)
        WebPinStore.save(webPins)
        loadWebIcons()
    }

    func removeWebPin(_ pin: WebPin) {
        webPins.removeAll { $0.url == pin.url }
        WebPinStore.save(webPins)
    }

    func icon(for pin: WebPin) -> NSImage {
        webIcons[pin.url] ?? WebIcons.placeholder(pin.url)
    }

    /// Reads saved site icons, and fetches the ones not saved yet.
    private func loadWebIcons() {
        for pin in webPins where webIcons[pin.url] == nil {
            if let saved = WebIcons.saved(pin.url) {
                webIcons[pin.url] = saved
            } else {
                WebIcons.fetch(pin.url) { [weak self] image in self?.webIcons[pin.url] = image }
            }
        }
    }

    // MARK: Downloads

    /// Downloads gets its own tile unless it is already pinned as a folder.
    var showsDownloadsTile: Bool { !folders.contains { DownloadsWatch.isDownloads($0.url) } }

    func downloadsBadge(for folder: URL) -> String? {
        !DesktopPrivacy.active && DownloadsWatch.isDownloads(folder) ? DownloadsBadge.text(newDownloads) : nil
    }

    func open(_ folder: DockLayout.Pin) {
        NSWorkspace.shared.open(folder.url)
    }

    /// Clicking a folder lists its newest items, as the macOS Dock's stacks do.
    func showStack(_ folder: DockLayout.Pin) {
        showStack(at: folder.url)
    }

    func showScreenshots() {
        if DesktopPrivacy.active { showShield() } else { ScreenshotStack.show() }
    }
    private func showShield() {
        showInbox(palette: .standard(dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]) == .darkAqua))
    }
    func showStack(at folder: URL) {
        guard !DesktopPrivacy.active else { return showShield() }
        if DownloadsWatch.isDownloads(folder) {
            downloadScan?.cancel()
            downloadScan = nil
            DownloadsWatch.markSeen()
            newDownloads = 0
        }
        FolderStackPopup.show(folder)
    }
    func openScreenshotsFolder() { NSWorkspace.shared.open(ScreenshotStack.folder) }
    func takeScreenshot() { ScreenshotStack.takeScreenshot() }

    func open(file: URL) {
        NSWorkspace.shared.open(file)
    }

    func showInFinder(_ entry: DockLayout.Entry) {
        guard let url = applicationURL(for: entry) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Editing

    func isPinned(_ entry: DockLayout.Entry) -> Bool {
        if case .pinned = entry { return true }
        return false
    }

    func remove(_ entry: DockLayout.Entry) {
        guard case .pinned(let app, _) = entry else { return }
        SystemDock.editTiles("persistent-apps") { DockLayout.removing(app.pin.url, from: $0) }
        refreshPins()
    }

    func remove(_ folder: DockLayout.Pin) {
        SystemDock.editTiles("persistent-others") { DockLayout.removing(folder.url, from: $0) }
        refreshPins()
    }

    /// Pins a running app that is not in the dock yet.
    func keep(_ entry: DockLayout.Entry) {
        guard case .running(let app) = entry, let url = app.url else { return }
        pin(url)
    }

    func pin(_ url: URL) {
        let name = Bundle(url: url)?.infoDictionary?["CFBundleDisplayName"] as? String
            ?? Bundle(url: url)?.infoDictionary?["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
        SystemDock.editTiles("persistent-apps") {
            DockLayout.adding(url, name: name, bundleID: Bundle(url: url)?.bundleIdentifier, to: $0)
        }
        refreshPins()
    }

    /// Lets the user choose apps to add.
    func chooseApps() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add to Dock"
        panel.message = "Choose apps to add to the A-Worthy dock."
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { panel.urls.forEach { self?.pin($0) } }
        }
    }

    func hide(_ entry: DockLayout.Entry) { runningApp(for: entry)?.hide() }
    func quit(_ entry: DockLayout.Entry) { runningApp(for: entry)?.terminate() }

    func isBin(_ entry: DockLayout.Entry) -> Bool {
        if case .pinned(let app, _) = entry { return app.action == "open-trash" }
        return false
    }

    /// Files dropped on an app open in it; files dropped on the Bin go to the Trash.
    func drop(_ urls: [URL], on entry: DockLayout.Entry) {
        if isBin(entry) {
            for url in urls { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        } else if let app = applicationURL(for: entry) {
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// The dock along the bottom of the screen, in the same sticker style as the top bar.
@MainActor
struct DockBar: View {
    @ObservedObject var model: DockModel
    let palette: DesktopFeaturesPalette
    /// The screen width, so the icons can be as large as fits.
    var screenWidth: CGFloat = 1470
    /// The height the macOS Dock holds at the bottom of the screen; the casing covers all of it.
    var reservedHeight: CGFloat = 0
    var previewLayout: DockWorkspace?
    // A stored value lets SwiftUI invalidate the view when only text scale changes.
    let readability = DesktopReadability.factor
    @ObservedObject private var appearance = SmartLauncherPreferences.shared
    private var readingSize: DockReadingSize { appearance.compact ? .standard : model.workspaces.size }
    private var activeLayout: DockWorkspace { previewLayout ?? model.workspaces.layout }

    /// As big as fits across the screen, from 44 up to 96 points, so captions stay easy to read.
    private var iconSize: CGFloat {
        if activeLayout != .classic { return readingSize.width }
        let count = CGFloat(model.pinnedGroups.count + model.extras.count + model.folders.count + 2
                            + (model.lessonStudentFolder == nil ? 0 : 1) + model.webPins.count
                            + (model.showsDownloadsTile ? 1 : 0))
        let separators = CGFloat((model.extras.isEmpty ? 0 : 1) + (model.webPins.isEmpty ? 0 : 1) + 2) * 14
        let fit = (screenWidth - 36 - separators) / max(count, 1) - 8
        return min(96 * DesktopReadability.factor, max(44, fit.rounded(.down)))
    }

    var body: some View {
        if activeLayout == .classic {
            originalDock
        } else {
            workspaceDock
                .environment(\.dockProof, previewLayout != nil)
                .environment(\.workspaceSize, readingSize)
                .environment(\.workspaceZoom, 1 + CGFloat(model.workspaces.magnification) / 100)
        }
    }

    private var originalDock: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(model.pinnedGroups) { group in
                switch group {
                case .single(let entry): tile(entry)
                case .stack(let name, let members): stackTile(name, members)
                }
            }
            if !model.extras.isEmpty {
                separator
                ForEach(model.extras) { entry in tile(entry) }
            }
            if !model.webPins.isEmpty {
                separator
                ForEach(model.webPins) { pin in webTile(pin) }
            }
            separator
            ForEach(model.folders, id: \.url) { folder in folderTile(folder) }
            if model.showsDownloadsTile { downloadsTile }
            screenshotsTile
            if let student = model.lessonStudentFolder { studentTile(student) }
            separator
            teachingTile
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(minHeight: max(0, reservedHeight - 8), alignment: .bottom)
        .background {
            let casing = RoundedRectangle(cornerRadius: 22, style: .continuous)
            casing.fill(palette.shadow).offset(x: 2, y: 3)
            if appearance.gradients && previewLayout == nil {
                TimelineView(.periodic(from: .now, by: 900)) { context in
                    casing.fill(appearance.gradient(for: activeLayout, date: context.date, dark: palette.dark))
                }
            } else { casing.fill(Color(nsColor: palette.surface)) }
            casing.strokeBorder(palette.outline, lineWidth: 2)
        }
        .contextMenu {
            Menu("Workspace") { WorkspaceChoices(settings: model.workspaces) }
            Button("Open A-Worthy Shitbox") { model.showInbox(palette: palette) }
            Button("Add App to Dock…") { model.chooseApps() }
            Button("Add Web Page to Dock…") { model.addWebPin() }
            Toggle("Always Show Names", isOn: Binding(get: { model.alwaysShowNames },
                                                      set: { _ in model.toggleAlwaysShowNames() }))
            stacksToggle
            if !model.badgesAllowed { Button("Show Unread Counts…") { model.showUnreadCounts() } }
        }
        .padding(.leading, 2)
        .padding(.bottom, 4)
        .padding(.trailing, 4)
        .padding(.top, 14)   // room for icons to grow on hover
        .fixedSize()
        .colorScheme(palette.dark ? .dark : .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("A-Worthy dock")
    }

    private var separator: some View {
        Rectangle().fill(palette.outline.opacity(0.45))
            .frame(width: 1.5, height: iconSize - 6)
            .padding(.horizontal, 4)
            .padding(.bottom, 9)
            .accessibilityHidden(true)
    }

    private var stacksToggle: some View {
        Toggle("Group Apps into Stacks", isOn: Binding(get: { model.stacksOn }, set: { _ in model.toggleStacks() }))
    }

    private func stackTile(_ name: String, _ members: [DockLayout.Entry]) -> some View {
        DockTile(image: model.stackIcon(members), name: name + ": " + members.map(model.name(for:)).joined(separator: ", "),
                 caption: name, running: members.contains(where: model.isRunning), badge: model.stackBadge(members),
                 launching: members.contains(where: model.isLaunching),
                 palette: palette, iconSize: iconSize, showNames: model.alwaysShowNames,
                 open: { model.openStack = model.openStack == name ? nil : name }, drop: nil) {
            ForEach(members) { member in
                Button("Open " + model.name(for: member)) { model.open(member) }
            }
            Divider()
            stacksToggle
        }
        .popover(isPresented: Binding(get: { model.openStack == name },
                                      set: { if !$0, model.openStack == name { model.openStack = nil } }),
                 arrowEdge: .top) {
            StackGrid(model: model, name: name, members: members, palette: palette)
        }
    }

    private func tile(_ entry: DockLayout.Entry, workspaceTool: WorkspaceTool? = nil) -> some View {
        DockTile(image: workspaceTool.map { model.workspaceImage($0, dark: palette.dark) } ?? model.icon(for: entry),
                 name: workspaceTool?.rawValue ?? model.name(for: entry), caption: workspaceTool?.rawValue ?? model.caption(for: entry),
                 running: model.isRunning(entry), badge: model.badge(for: entry), warning: model.warning(for: entry),
                 launching: model.isLaunching(entry),
                 palette: palette, iconSize: iconSize, showNames: model.alwaysShowNames,
                 open: { model.moreOpen = false; model.click(entry) },
                 drop: .app(isBin: model.isBin(entry)) { model.drop($0, on: entry) }) {
            let recent = model.recentFiles(for: entry)
            if !recent.isEmpty {
                Section("Recent") {
                    ForEach(recent, id: \.self) { url in
                        Button(url.lastPathComponent) { model.open(file: url) }
                    }
                }
                Divider()
            }
            Button("Open") { model.open(entry) }
            if let saved = model.savedWindows(for: entry) {
                Button(saved) { model.reopenSavedWindows(for: entry) }
            }
            if model.canPinCurrentPage(entry) {
                Button("Pin Current Page to Dock") { model.pinCurrentPage(of: entry) }
            }
            if !model.isBin(entry) {
                Button("Show in Finder") { model.showInFinder(entry) }
            }
            Divider()
            if workspaceTool == nil {
                if model.isPinned(entry) {
                    Button("Remove from Dock") { model.remove(entry) }
                } else {
                    Button("Keep in Dock") { model.keep(entry) }
                }
            } else {
                Menu("Workspace") { WorkspaceChoices(settings: model.workspaces) }
            }
            Button("Add App to Dock…") { model.chooseApps() }
            if model.isRunning(entry) && !model.isBin(entry) {
                Divider()
                Button("Hide") { model.hide(entry) }
                Button("Quit") { model.quit(entry) }
            }
        }
    }

    @ViewBuilder private var teachingTile: some View {
        if model.teaching {
            // The caption is the lesson timer while teaching, ticking each second.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let timer = model.lessonCaption(at: context.date)
                teachingTile(caption: timer.text, phase: timer.phase)
            }
        } else if model.offeredLesson != nil {
            teachingTile(caption: "Start?", phase: nil, offer: true)
        } else {
            teachingTile(caption: "Teach", phase: nil)
        }
    }

    private func teachingTile(caption: String, phase: LessonTimer.Phase?, offer: Bool = false) -> some View {
        var name = model.teaching
            ? "Stop teaching, lesson timer \(caption)" + (phase == .over ? " over time" : "")
            : offer ? "\((DesktopPrivacy.active ? nil : model.offeredLesson?.title) ?? "A lesson") is starting. Start teaching mode" : "Teaching mode"
        if let low = model.lowBattery { name += ", battery low at \(low)%, plug in before the lesson" }
        let sticker = DockStickers.shared["Teach"]
        return DockTile(image: sticker ?? AWorthyIcon.image(.teach(live: model.teaching), dark: palette.dark),
                        name: name, caption: caption, running: model.teaching,
                        badge: model.lowBattery.map { "\($0)%" },
                        liveLesson: model.teaching && sticker != nil,
                        captionStyle: offer ? .offer : CaptionStyle(phase),
                        palette: palette, iconSize: iconSize,
                        showNames: model.alwaysShowNames || model.teaching || offer, open: { model.toggleTeaching() }, drop: nil) {
            if offer, let lesson = model.offeredLesson {
                Text(DesktopPrivacy.active ? "A lesson is starting" : "\(lesson.title) is starting")
                Button("Not Now") { model.dismissOffer() }
                Divider()
            }
            if let low = model.lowBattery {
                Text("Battery at \(low)%: plug in before the lesson")
                Divider()
            }
            Button((model.teaching ? "Stop Teaching" : "Start Teaching")
                   + (model.shortcutWorks ? "  " + TeachingShortcut.label : "")) { model.toggleTeaching() }
            if model.teaching { Button("Restart Lesson Timer") { model.restartLessonTimer() } }
            Menu("Lesson Length") {
                Toggle("No Limit (count up)", isOn: Binding(get: { model.lessonMinutes == nil },
                                                           set: { if $0 { model.setLessonLength(nil) } }))
                Divider()
                ForEach(LessonTimer.lengths, id: \.self) { minutes in
                    Toggle(Self.lengthName(minutes),
                           isOn: Binding(get: { model.lessonMinutes == minutes },
                                         set: { if $0 { model.setLessonLength(minutes) } }))
                }
            }
            if !model.monthHours.isEmpty {
                Divider()
                Section("This Month") {
                    ForEach(model.monthHours, id: \.student) { row in
                        Text("\(row.student): \(LessonLog.duration(row.minutes))")
                    }
                    if model.monthHours.count > 1 {
                        Text("Total: \(LessonLog.duration(model.monthHours.reduce(0) { $0 + $1.minutes }))")
                    }
                }
            }
            if model.hasLessonLog { Button("Open Lesson Log") { model.openLessonLog() } }
            Divider()
            Button("Choose Teaching Folder…") { model.chooseTeachingFolder() }
            if let folder = model.lessonStudentFolder ?? model.materialsFolder {
                Text(DesktopPrivacy.active ? "Class folder" : "Opens \(folder.lastPathComponent)")
            }
        }
    }

    /// "45 minutes", "1 hour", "1½ hours", "2 hours".
    private static func lengthName(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minutes" }
        let hours = minutes / 60, half = minutes % 60 == 30
        return "\(hours)" + (half ? "½" : "") + (hours == 1 && !half ? " hour" : " hours")
    }

    /// The student folder of the lesson being taught, pinned while teaching.
    private func studentTile(_ folder: URL) -> some View {
        let label = DesktopPrivacy.active ? "Class" : folder.lastPathComponent
        return DockTile(image: model.icon(at: folder), name: "Student folder " + label,
                 caption: label, running: true, palette: palette, iconSize: iconSize, showNames: model.alwaysShowNames,
                 open: { model.showStack(at: folder) }, drop: .folder(folder)) {
            Button("Open \(label)") { model.open(file: folder) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        }
    }

    private var screenshotsTile: some View {
        DockTile(image: DockStickers.shared["Shots"] ?? AWorthyIcon.image(.screenshots, dark: palette.dark),
                 name: "Screenshots", caption: "Shots",
                 running: false, palette: palette, iconSize: iconSize, showNames: model.alwaysShowNames, open: { model.showScreenshots() }, drop: nil) {
            Button("Show Newest Screenshots") { model.showScreenshots() }
            Button("Take Screenshot…") { model.takeScreenshot() }
            Divider()
            Button("Open Screenshots Folder") { model.openScreenshotsFolder() }
            Text("Hold Option in the list to copy a screenshot")
        }
    }

    private func webTile(_ pin: WebPin) -> some View {
        DockTile(image: model.icon(for: pin), name: "\(pin.title), web page, \(pin.url.host() ?? "")",
                 caption: WebPin.caption(for: pin.url), running: false, palette: palette, iconSize: iconSize,
                 showNames: model.alwaysShowNames, open: { model.openWebPin(pin) }, drop: nil) {
            Button("Open \(pin.title)") { model.openWebPin(pin) }
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(pin.url.absoluteString, forType: .string)
            }
            Divider()
            Button("Remove from Dock") { model.removeWebPin(pin) }
            Button("Add Web Page to Dock…") { model.addWebPin() }
        }
    }

    private var downloadsTile: some View {
        let folder = DownloadsWatch.folder
        return DockTile(image: model.downloadsArtwork, name: "Downloads", caption: "Downloads", running: false,
                        badge: model.downloadsBadge(for: folder), palette: palette, iconSize: iconSize,
                        showNames: model.alwaysShowNames, open: { model.showStack(at: folder) },
                        drop: .folder(folder)) {
            Button("Show Newest Downloads") { model.showStack(at: folder) }
            Button("Open Downloads Folder") { model.open(file: folder) }
        }
    }

    private func folderTile(_ folder: DockLayout.Pin) -> some View {
        let label = DesktopPrivacy.active ? "Folder" : folder.name
        return DockTile(image: model.icon(for: folder), name: label, caption: label,
                 running: false, badge: model.downloadsBadge(for: folder.url), palette: palette, iconSize: iconSize, showNames: model.alwaysShowNames,
                 open: { model.showStack(folder) }, drop: .folder(folder.url)) {
            Button("Open \(label)") { model.open(folder) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
            Divider()
            Button("Remove from Dock") { model.remove(folder) }
            Button("Add App to Dock…") { model.chooseApps() }
        }
    }
}

/// A stack's apps popped up above its tile: large icons with their names, unread counts and running dots.
/// Clicking one opens it; the number keys 1 to 9 open them in order.
@MainActor
private struct StackGrid: View {
    @ObservedObject var model: DockModel
    let name: String
    let members: [DockLayout.Entry]
    let palette: DesktopFeaturesPalette

    var body: some View {
        VStack(spacing: 10) {
            Text(name)
                .font(TopBarTypography.font(20, weight: 900))
                .foregroundStyle(Color(nsColor: palette.foreground))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(136), spacing: 12), count: members.count == 4 ? 2 : min(members.count, 3)),
                      spacing: 14) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    StackGridButton(image: model.icon(for: member), name: model.name(for: member),
                                    running: model.isRunning(member), badge: model.badge(for: member),
                                    number: index + 1, palette: palette) {
                        model.openStack = nil
                        model.open(member)
                    }
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: palette.surface))
        .colorScheme(palette.dark ? .dark : .light)
        .background {
            // The number keys open the apps in order.
            ForEach(Array(members.prefix(9).enumerated()), id: \.element.id) { index, member in
                Button("") { model.openStack = nil; model.open(member) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
                    .opacity(0)
            }
        }
    }
}

@MainActor
private struct StackGridButton: View {
    let image: NSImage
    let name: String
    let running: Bool
    let badge: String?
    let number: Int
    let palette: DesktopFeaturesPalette
    let open: () -> Void
    @StateObject private var state = DockTileState()

    var body: some View {
        Button(action: open) {
            VStack(spacing: 4) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 100, height: 100)
                    .overlay(alignment: .topTrailing) {
                        if let badge {
                            Text(badge)
                                .font(TopBarTypography.font(14, weight: 900))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 26, minHeight: 26)
                                .background(Color(red: 0.89, green: 0.22, blue: 0.21), in: Capsule())
                                .offset(x: 6, y: -4)
                        }
                    }
                Text(name)
                    .font(TopBarTypography.font(17, weight: 800))
                    .foregroundStyle(Color(nsColor: palette.foreground))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Circle()
                    .fill(running ? palette.focus : .clear)
                    .frame(width: 7, height: 7)
            }
            .padding(.vertical, 10)
            .frame(width: 136)
            .background(state.hovering ? palette.outline.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { state.hovering = $0 }
        .help("\(name)  (\(number))")
        .accessibilityLabel([name, running ? "running" : nil, badge.map { "\($0) unread" }].compactMap { $0 }.joined(separator: ", "))
    }
}

@MainActor
private struct DockTile<Menu: View>: View {
    let image: NSImage
    let name: String
    /// Printed in Nunito on a navy bar along the bottom of the tile.
    let caption: String
    let running: Bool
    var badge: String? = nil
    /// A missing permission, marked by a small warning sign in the icon's bottom corner.
    var warning: String? = nil
    /// Bounces while the app is opening.
    var launching = false
    var liveLesson = false
    var captionStyle = CaptionStyle(nil)
    let palette: DesktopFeaturesPalette
    let iconSize: CGFloat
    /// Off: the caption appears only while the pointer is over the tile or a file is dragged onto it.
    var showNames = true
    var expandable = false
    var dropCaption: String? = nil
    let open: () -> Void
    let drop: DockFileDrop?
    @ViewBuilder let menu: () -> Menu
    @StateObject private var state = DockTileState()

    @Environment(\.workspaceSize) private var readingSize
    @Environment(\.workspaceZoom) private var hoverZoom
    private var captionShown: Bool {
        readingSize != nil || showNames || state.hovering || state.targeted
    }

    @Environment(\.dockProof) private var proof

    var body: some View {
        if proof { artwork } else { interactiveTile }
    }

    private var artwork: some View {
        VStack(spacing: 3) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                // With its caption the artwork fills the top of the tile and the Nunito caption bar
                // sits below it; without, the artwork grows to fill the tile.
                .frame(width: iconSize * (readingSize != nil ? 0.73 : captionShown ? 0.78 : 0.9), height: iconSize * (readingSize != nil ? 0.73 : captionShown ? 0.78 : 0.9))
                .overlay(alignment: .topLeading) {
                    if liveLesson {
                        Circle().fill(.red)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .frame(width: iconSize * 0.17, height: iconSize * 0.17)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if expandable {
                        Image(systemName: "chevron.up")
                            .font(.system(size: iconSize * 0.11, weight: .black))
                            .foregroundStyle(.white)
                            .frame(width: iconSize * 0.23, height: iconSize * 0.23)
                            .background(Color(red: 0.12, green: 0.19, blue: 0.31), in: Circle())
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .offset(x: iconSize * 0.08)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: iconSize, height: iconSize, alignment: captionShown ? .top : .center)
                .overlay(alignment: .bottom) { if captionShown { captionBar(state.targeted ? dropCaption ?? caption : caption).transition(.opacity) } }
                .animation(.easeOut(duration: 0.15), value: captionShown)
                .overlay(alignment: .topTrailing) { badge.map(badgeView) }
                .overlay(alignment: .bottomLeading) { if warning != nil { warningView } }
                .scaleEffect(state.hovering || state.targeted ? hoverZoom : 1, anchor: .bottom)
                .modifier(LaunchBounce(active: launching, height: iconSize * 0.16))
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: state.hovering || state.targeted)
            Circle()
                .fill(running ? palette.focus : .clear)
                .frame(width: 6, height: 6)
        }
        .contentShape(Rectangle())
    }

    private var interactiveTile: some View {
        Button(action: open) { artwork }
        .buttonStyle(.plain)
        .onHover { state.hovering = $0 }
        .zIndex(state.hovering || state.targeted ? 1 : 0)
        .contextMenu(menuItems: menu)
        .onDrop(of: [.fileURL], isTargeted: drop == nil ? nil : $state.targeted) { providers in
            guard let drop = drop?.handler(for: providers) else { return false }
            Task { @MainActor in
                var urls: [URL] = []
                for provider in providers {
                    if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                        urls.append(url)
                    } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                              let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    }
                }
                if !urls.isEmpty { drop(urls) }
            }
            return true
        }
        .help(warning.map { name + "\n" + $0 + " Click to fix." } ?? name)
        .accessibilityLabel([name, running ? "running" : nil, badge.map { "\($0) unread" }, warning]
            .compactMap { $0 }.joined(separator: ", "))
    }
}

extension DockTile {
    /// The yellow warning sign for a missing permission.
    var warningView: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: iconSize * 0.2, weight: .bold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.black, .yellow)
            .shadow(color: .black.opacity(0.35), radius: 1)
            .offset(x: iconSize * 0.02, y: captionShown ? -iconSize * 0.3 : 0)
            .accessibilityHidden(true)
    }

    /// The red unread count in the icon's top corner.
    func badgeView(_ text: String) -> some View {
        Text(text)
            .font(TopBarTypography.font(iconSize * 0.17 / DesktopReadability.factor, weight: 900))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, iconSize * 0.06)
            .frame(minWidth: iconSize * 0.26, minHeight: iconSize * 0.26)
            .background(Color(red: 0.89, green: 0.22, blue: 0.21), in: Capsule())
            .overlay { Capsule().strokeBorder(.white, lineWidth: 1.5) }
            .offset(x: -iconSize * 0.02, y: iconSize * 0.02)
            .accessibilityHidden(true)
    }

    /// The navy caption bar with white heavy lettering, sized like the ones drawn into the A-Worthy icons.
    func captionBar(_ text: String) -> some View {
        Text(text)
            .font(TopBarTypography.font(readingSize?.font ?? iconSize * 0.24 / DesktopReadability.factor, weight: 950))
            .foregroundStyle(captionStyle.text)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(readingSize == nil ? 0.5 : 1)
            .padding(.horizontal, readingSize == nil ? iconSize * 0.06 : 3)
            .frame(width: iconSize, height: iconSize * (readingSize == nil ? 0.33 : 0.25))
            .background(captionStyle.bar, in: RoundedRectangle(cornerRadius: iconSize * 0.08))
            .overlay { RoundedRectangle(cornerRadius: iconSize * 0.08).strokeBorder(.white.opacity(0.9), lineWidth: 1.2) }
            .offset(y: readingSize == nil ? -iconSize * 0.07 : 0)
            .accessibilityHidden(true)
    }
}

/// The caption bar's colours: navy normally, gold in a lesson's last five minutes, coral once it runs over.
struct CaptionStyle {
    let bar: Color
    let text: Color

    init(_ phase: LessonTimer.Phase?) {
        switch phase {
        case .endingSoon?: bar = StickerPalette.gold; text = StickerPalette.ink
        case .over?: bar = StickerPalette.coral; text = .white
        default: bar = Color(red: 0.13, green: 0.17, blue: 0.27); text = .white
        }
    }

    private init(bar: Color, text: Color) {
        self.bar = bar
        self.text = text
    }

    /// Mint, inviting a click when a lesson is starting.
    static let offer = CaptionStyle(bar: StickerPalette.mint, text: StickerPalette.ink)
}

/// A plain @State needs the SwiftUI macro plugin, which only full Xcode ships.
@MainActor
private final class DockTileState: ObservableObject {
    @Published var hovering = false
    @Published var targeted = false
}

/// The A-Worthy dock sits at the bottom edge of each ordinary desktop.
@MainActor
final class DockPresentation: NSObject {
    private var panel: NSPanel?
    private var host: NSHostingView<DockBar>?
    private let model = DockModel()
    var workspaceModel: DockModel { model }
    /// The student folder for the lesson under way, from the calendar.
    var lessonFolder: (() -> URL?)? {
        get { model.lessonFolderProvider }
        set { model.lessonFolderProvider = newValue }
    }
    /// Today's calendar events, for the lesson offer and the battery warning.
    var lessons: (() -> [AgendaEvent])? {
        get { model.lessonsProvider }
        set { model.lessonsProvider = newValue }
    }
    private var changes: Any?
    private var palette: DesktopFeaturesPalette?
    /// Keeps the dock off screen until the pointer reaches the bottom edge.
    var autoHide = false {
        didSet {
            guard autoHide != oldValue else { return }
            revealed = !autoHide
            watchPointer()
            reposition()
        }
    }
    private var styleUpdates: AnyCancellable?
    private var revealed = true
    private var pointerTimer: Timer?
    private var edge = DockEdgeTracker()
    private let handle = DockHandle()
    private var hiddenForFullScreen = false

    func show(palette: DesktopFeaturesPalette) {
        if let host {
            self.palette = palette
            host.rootView = DockBar(model: model, palette: palette, screenWidth: Self.screenWidth,
                                    reservedHeight: Self.reservedHeight)
            reposition()
            return
        }
        let host = NSHostingView(rootView: DockBar(model: model, palette: palette, screenWidth: Self.screenWidth,
                                                   reservedHeight: Self.reservedHeight))
        self.palette = palette
        let panel = DockPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Take the mouse over clear areas too, so the macOS Dock behind never shows its own labels.
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = DesktopPanelVisibility.collectionBehavior
        self.host = host
        self.panel = panel
        // Resize when apps start or quit.
        changes = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.reposition() }
        }
        styleUpdates = SmartLauncherPreferences.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.reposition() }
        }
        model.start()
        revealed = !autoHide
        setHiddenForFullScreen(hiddenForFullScreen)
    }

    func setHiddenForFullScreen(_ hidden: Bool) {
        hiddenForFullScreen = hidden
        guard let panel else { return }
        watchPointer()
        if hidden {
            handle.hide()
            if model.moreOpen { model.moreOpen = false }
            if model.openStack != nil { model.openStack = nil }
            revealed = !autoHide
            DesktopPanelVisibility.suspendForFullScreen(panel)
            return
        }
        guard !NSScreen.screens.isEmpty else { return }
        reposition()
        DesktopPanelVisibility.showOnDesktop(panel)
    }

    /// Polls the pointer while auto-hide is on. The timer runs only in the default run loop mode, so the
    /// dock stays up while one of its menus is open.
    private func watchPointer() {
        pointerTimer?.invalidate()
        pointerTimer = nil
        edge = DockEdgeTracker()
        guard !hiddenForFullScreen, autoHide, panel != nil else { return }
        pointerTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
    }

    private func followPointer() {
        guard !hiddenForFullScreen, let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let settings = model.workspaces
        let show = edge.shouldShow(revealed: revealed, point: NSEvent.mouseLocation, screen: screen.frame,
            panel: panel.frame, menuOpen: model.moreOpen || model.openStack != nil,
            sensitivity: settings.sensitivity, grace: settings.grace, now: ProcessInfo.processInfo.systemUptime)
        guard show != revealed else { return }
        revealed = show
        if show { DesktopPanelVisibility.showOnDesktop(panel) }
        reposition(animated: true)
    }

    func hide() {
        handle.hide()
        guard let panel else { return }
        pointerTimer?.invalidate()
        pointerTimer = nil
        model.stop()
        changes = nil
        panel.close()
        self.panel = nil
        host = nil
    }

    private static var screenWidth: CGFloat { (NSScreen.main ?? NSScreen.screens.first)?.frame.width ?? 1470 }
    private static var reservedHeight: CGFloat {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return 0 }
        return screen.visibleFrame.minY - screen.frame.minY
    }

    private func reposition(animated: Bool = false) {
        guard !hiddenForFullScreen, let panel, let host, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        handle.place(on: screen, show: autoHide && !revealed && model.workspaces.showsHandle)
        // The space the macOS Dock holds changes as apps start and quit; keep covering all of it.
        if let palette, host.rootView.reservedHeight != Self.reservedHeight || host.rootView.screenWidth != Self.screenWidth
            || host.rootView.readability != DesktopReadability.factor {
            host.rootView = DockBar(model: model, palette: palette, screenWidth: Self.screenWidth,
                                    reservedHeight: Self.reservedHeight)
        }
        let size = host.fittingSize
        let width = min(size.width, screen.frame.width - 16)
        let y = revealed ? screen.frame.minY : screen.frame.minY - size.height
        let frame = NSRect(x: screen.frame.midX - width / 2, y: y, width: width, height: size.height)
        guard animated else {
            panel.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: revealed ? .easeOut : .easeIn)
            panel.animator().setFrame(frame, display: true)
        }
    }
}

/// Lets the dock's context menus and drops work without making A-Worthy Desktop the active app.
private final class DockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // Auto-hide parks the dock below the screen; AppKit would otherwise pull it back into view.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// While the A-Worthy dock is on, the macOS Dock sits behind it at the bottom, always shown, holding only
/// Finder and the Bin at a large size. macOS keeps windows clear of the space the Dock takes, so windows
/// open and maximise above the A-Worthy dock. The Dock's earlier settings, pinned apps included, are kept
/// in a backup: the A-Worthy dock shows those pins, and turning it off puts everything back.
enum SystemDock {
    static var backupURL: URL {
        URL.applicationSupportDirectory.appending(path: "A-Worthy Desktop/macos-dock-backup.plist")
    }

    static var isTakenOver: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    /// The macOS Dock's tile size while it holds space for the A-Worthy dock.
    static let reservingTileSize = 76

    /// The pinned apps and folders to show: from the backup while taken over, otherwise from the Dock itself.
    static func tiles(_ key: String) -> [[String: Any]] {
        if isTakenOver, let data = try? Data(contentsOf: backupURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            return plist[key] as? [[String: Any]] ?? []
        }
        return UserDefaults(suiteName: "com.apple.dock")?.array(forKey: key) as? [[String: Any]] ?? []
    }

    /// Changes the pinned items the A-Worthy dock shows. They live in the backup while the A-Worthy dock
    /// is on, so the macOS Dock gets the same items back when it is turned off.
    static func editTiles(_ key: String, _ change: ([[String: Any]]) -> [[String: Any]]) {
        guard isTakenOver, let data = try? Data(contentsOf: backupURL),
              var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return }
        plist[key] = change(plist[key] as? [[String: Any]] ?? [])
        guard let updated = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else { return }
        try? updated.write(to: backupURL, options: .atomic)
    }

    static func takeOver() {
        guard !isTakenOver else { return }
        try? FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard run("/usr/bin/defaults", ["export", "com.apple.dock", backupURL.path]), isTakenOver else { return }
        let domain = "com.apple.dock" as CFString
        let values: [String: Any] = ["persistent-apps": [Any](), "persistent-others": [Any](), "autohide": false,
                                     "tilesize": reservingTileSize, "magnification": false, "show-recents": false,
                                     "minimize-to-application": true, "orientation": "bottom"]
        for (key, value) in values { CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, domain) }
        CFPreferencesAppSynchronize(domain)
        run("/usr/bin/killall", ["Dock"])
    }

    /// Auto-hides the macOS Dock behind the A-Worthy dock, so it holds no space, with a long delay so it
    /// never slides up itself when the pointer reaches the bottom edge.
    static func setAutoHide(_ autoHide: Bool) {
        guard isTakenOver else { return }
        let domain = "com.apple.dock" as CFString
        let current = CFPreferencesCopyAppValue("autohide" as CFString, domain) as? Bool ?? false
        guard current != autoHide else { return }
        CFPreferencesSetAppValue("autohide" as CFString, autoHide as CFPropertyList, domain)
        CFPreferencesSetAppValue("autohide-delay" as CFString, autoHide ? 1000.0 as CFPropertyList : nil, domain)
        CFPreferencesAppSynchronize(domain)
        run("/usr/bin/killall", ["Dock"])
    }

    static func restore() {
        guard isTakenOver else { return }
        if run("/usr/bin/defaults", ["import", "com.apple.dock", backupURL.path]) {
            try? FileManager.default.removeItem(at: backupURL)
        }
        run("/usr/bin/killall", ["Dock"])
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}


// MARK: Workspace Docks

private extension DockBar {
    var tools: [WorkspaceTool] { previewLayout?.tools ?? model.workspaces.orderedTools }
    var bin: DockLayout.Entry? { model.pinned.first(where: model.isBin) }
    var capacity: Int { readingSize.capacity(screenWidth: screenWidth, hasBin: bin != nil) }

    @ViewBuilder var workspaceDock: some View {
        if previewLayout != nil { workspaceStrip }
        else { liveWorkspace }
    }

    var workspaceStrip: some View {
        let scale = readability
        return HStack(alignment: .bottom, spacing: 8 * scale) {
            ForEach(Array(tools.prefix(capacity)), id: \.self) { tool in
                moveableTile(tool)
            }
            separator
            inboxTile
            moreTile
            if let bin { tile(bin) }
        }
        .padding(.horizontal, 8 * scale)
        .padding(.top, 8 * scale)
        .padding(.bottom, 6 * scale)
        .frame(minHeight: max(0, reservedHeight - 8))
        .background {
            let casing = RoundedRectangle(cornerRadius: 26)
            casing.fill(palette.shadow).offset(x: 2, y: 3)
            if appearance.gradients && previewLayout == nil {
                TimelineView(.periodic(from: .now, by: 900)) { context in
                    casing.fill(appearance.gradient(for: activeLayout, date: context.date, dark: palette.dark))
                }
            } else { casing.fill(Color(nsColor: palette.surface)) }
            casing.strokeBorder(palette.outline, lineWidth: 2)
        }
        .padding(.top, 20 * scale)
        .padding(.bottom, 4)
        .fixedSize()
        .colorScheme(palette.dark ? .dark : .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(activeLayout.rawValue + " Dock")
    }

    var liveWorkspace: some View {
        workspaceStrip
        .contextMenu {
            WorkspaceChoices(settings: model.workspaces)
            Divider()
            Button("Open A-Worthy Shitbox") { model.showInbox(palette: palette) }
            Button("Add App to More…") { model.chooseApps() }
            Button("Add Web Page to More…") { model.addWebPin() }
        }
    }

    @ViewBuilder func moveableTile(_ tool: WorkspaceTool) -> some View {
        if model.workspaces.unlocked && previewLayout == nil {
            workspaceTile(tool)
                .draggable("aworthy-layout/" + tool.rawValue)
                .dropDestination(for: String.self) { values, _ in
                    guard values.count == 1, let value = values.first, value.hasPrefix("aworthy-layout/") else { return false }
                    return model.workspaces.swap(String(value.dropFirst("aworthy-layout/".count)), with: tool)
                }
        } else {
            workspaceTile(tool)
        }
    }

    @ViewBuilder func workspaceTile(_ tool: WorkspaceTool) -> some View {
        switch tool {
        case .teach: teachingTile
        case .screenshots: screenshotsTile
        case .classFolder: classTile
        case .chatGPT, .claude: assistantTile(tool)
        default:
            if let app = model.workspaceEntry(tool) {
                tile(app, workspaceTool: tool)
            } else if let url = tool.website {
                DockTile(image: model.workspaceImage(tool, dark: palette.dark), name: tool.rawValue + " website",
                         caption: tool.rawValue, running: false, palette: palette, iconSize: iconSize,
                         open: { model.moreOpen = false; NSWorkspace.shared.open(url) }, drop: nil) {
                    Button("Open " + tool.rawValue) { NSWorkspace.shared.open(url) }
                    Button("Copy Address") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    }
                }
            } else {
                DockTile(image: AWorthyIcon.image(.search, dark: palette.dark), name: tool.rawValue + " unavailable",
                         caption: tool.rawValue, running: false, warning: "App not installed",
                         palette: palette, iconSize: iconSize, open: {
                    let alert = NSAlert()
                    alert.messageText = "Couldn’t find " + tool.rawValue
                    alert.informativeText = "Check that the app is installed. The Dock checks again every 30 seconds."
                    alert.runModal()
                }, drop: nil) { Text("App unavailable") }
            }
        }
    }

    func assistantTile(_ tool: WorkspaceTool) -> some View {
        let members = tool.menuMembers
        let entries = members.compactMap { model.workspaceEntry($0) }
        let title = members.map(\.rawValue).joined(separator: " & ")
        let key = "workspace." + tool.rawValue
        return DockTile(image: model.workspaceImage(tool, dark: palette.dark), name: "Choose " + title,
                        caption: tool.rawValue, running: entries.contains(where: model.isRunning),
                        badge: model.stackBadge(entries), launching: entries.contains(where: model.isLaunching),
                        palette: palette, iconSize: iconSize, expandable: true,
                        open: { model.openStack = model.openStack == key ? nil : key }, drop: nil) {
            ForEach(members, id: \.self) { member in
                Button("Open " + member.rawValue) { openAssistant(member) }
                    .disabled(model.workspaceEntry(member) == nil && member.website == nil)
            }
        }
        .popover(isPresented: Binding(get: { model.openStack == key },
                                      set: { if !$0, model.openStack == key { model.openStack = nil } }),
                 arrowEdge: .top) {
            VStack(spacing: 10) {
                Text(title)
                    .font(TopBarTypography.font(20, weight: 900))
                    .foregroundStyle(Color(nsColor: palette.foreground))
                HStack(spacing: 12) {
                    ForEach(Array(members.enumerated()), id: \.element) { index, member in
                        let entry = model.workspaceEntry(member)
                        let available = entry != nil || member.website != nil
                        StackGridButton(image: model.workspaceImage(member, dark: palette.dark),
                                        name: member.rawValue, running: entry.map(model.isRunning) ?? false,
                                        badge: entry.flatMap(model.badge(for:)), number: index + 1,
                                        palette: palette) { openAssistant(member) }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
                            .disabled(!available)
                            .opacity(available ? 1 : 0.45)
                            .help(available ? "Open " + member.rawValue : member.rawValue + " is not installed")
                    }
                }
            }
            .padding(20)
            .background(Color(nsColor: palette.surface))
            .colorScheme(palette.dark ? .dark : .light)
        }
    }

    func openAssistant(_ tool: WorkspaceTool) {
        model.openStack = nil
        model.moreOpen = false
        if let entry = model.workspaceEntry(tool) { model.open(entry) }
        else if let url = tool.website { NSWorkspace.shared.open(url) }
    }

    var classTile: some View {
        let folder = model.lessonStudentFolder ?? model.materialsFolder
        return DockTile(image: model.workspaceImage(.classFolder, dark: palette.dark),
                        name: DesktopPrivacy.active ? "Class folder" : (folder.map { "Class folder · " + $0.lastPathComponent } ?? "Choose a class folder"),
                        caption: "Class", running: false, palette: palette, iconSize: iconSize,
                        open: {
            model.moreOpen = false
            if let folder { model.open(file: folder) } else { model.chooseTeachingFolder() }
        }, drop: folder.map { .folder($0, inboxOnly: true) }) {
            if let folder {
                Button(DesktopPrivacy.active ? "Open class folder" : "Open " + folder.lastPathComponent) { model.open(file: folder) }
                Button("Show Newest Materials") { model.showStack(at: folder) }
            }
            Button("Choose Teaching Folder…") { model.chooseTeachingFolder() }
        }
    }

    var inboxTile: some View {
        DockShelfTile(model: model, tools: model.inbox.tools, palette: palette, iconSize: iconSize,
                      proof: previewLayout != nil)
    }

    @ViewBuilder var moreTile: some View {
        if previewLayout != nil {
            moreButton
        } else {
            moreButton.popover(isPresented: $model.moreOpen, arrowEdge: .top) {
                moreContents
                    .environment(\.workspaceSize, readingSize)
                    .environment(\.workspaceZoom, 1 + CGFloat(model.workspaces.magnification) / 100)
            }
        }
    }

    var moreButton: some View {
        DockTile(image: DockStickers.shared["More"] ?? AWorthyIcon.image(.more, dark: palette.dark),
                 name: "More apps and folders",
                 caption: "More", running: false, palette: palette, iconSize: iconSize,
                 open: { model.moreOpen.toggle() }, drop: nil) {
            WorkspaceChoices(settings: model.workspaces)
            Divider()
            Button("Add App…") { model.chooseApps() }
            Button("Add Web Page…") { model.addWebPin() }
            if !model.badgesAllowed { Button("Show Unread Counts…") { model.showUnreadCounts() } }
        }
    }

    var moreContents: some View {
        let assistants: [WorkspaceTool] = model.teaching ? [] : [.chatGPT, .claude].filter { !tools.contains($0) }
        let displayed = Set((tools + assistants).flatMap(\.menuMembers).flatMap(\.bundleIDs))
        let remaining = (model.pinned + model.extras).filter { entry in
            !model.isBin(entry) && !displayed.contains(model.bundleID(for: entry) ?? "")
        }
        let columns = min(4, max(1, Int((screenWidth - 72) / (iconSize + 16))))
        let height = min(490, max(180, (NSScreen.main?.visibleFrame.height ?? 800) - iconSize - 240))
        return VStack(spacing: 14) {
            HStack {
                Text("More").font(TopBarTypography.font(22, weight: 950))
                Spacer()
                Menu("Add", systemImage: "plus") {
                    Button("App…") { model.moreOpen = false; model.chooseApps() }
                    Button("Web Page…") { model.moreOpen = false; model.addWebPin() }
                }.fixedSize()
                WorkspaceSwitcher(settings: model.workspaces, compact: false,
                                  inbox: { model.showInbox(palette: palette) })
            }
            WorkspaceGroups(model: model, palette: palette)
            Divider()
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(iconSize), spacing: 16), count: columns), spacing: 16) {
                    ForEach(Array(tools.dropFirst(capacity)), id: \.self) { tool in moveableTile(tool) }
                    ForEach(assistants, id: \.self) { assistantTile($0) }
                    if !tools.contains(.teach) { teachingTile }
                    if !tools.contains(.screenshots) { screenshotsTile }
                    if model.showsDownloadsTile { downloadsTile }
                    if let student = model.lessonStudentFolder, !tools.contains(.classFolder) { studentTile(student) }
                    ForEach(model.folders, id: \.url) { folder in folderTile(folder) }
                    ForEach(model.webPins) { pin in webTile(pin) }
                    ForEach(remaining) { app in tile(app) }
                }.padding(.vertical, 14)
            }.frame(height: height)
        }
        .padding(18)
        .frame(width: CGFloat(columns) * (iconSize + 16) + 42)
        .background(Color(nsColor: palette.surface))
        .foregroundStyle(Color(nsColor: palette.foreground))
        .colorScheme(palette.dark ? .dark : .light)
    }
}


/// A drop stages references in the same shelf as the file browser. Only an
/// explicit click on the counter or its menu opens a window.
private struct DockShelfTile: View {
    @ObservedObject var model: DockModel
    @ObservedObject var tools: InboxToolkit
    @ObservedObject private var privacy = DesktopPrivacy.shared
    let palette: DesktopFeaturesPalette
    let iconSize: CGFloat
    let proof: Bool

    private func showShelf() {
        guard !DesktopPrivacy.active else { return }
        model.inbox.prepare(.shelf)
        model.showInbox(palette: palette)
    }

    var body: some View {
        let shielded = privacy.policy.active
        let count = tools.shelf.files.count
        DockTile(image: DockStickers.shared["Shitbox"] ?? AWorthyIcon.image(.inbox, dark: palette.dark),
                 name: shielded ? "A-Worthy Shitbox" : "A-Worthy Shitbox · Drop files here to add them to Shelf",
                 caption: "Shitbox", running: false, palette: palette, iconSize: iconSize, dropCaption: "+ Shelf",
                 open: { model.showInbox(palette: palette) },
                 drop: shielded ? nil : .app(isBin: false, perform: model.inbox.collectFromDock)) {
            Button("Open A-Worthy Shitbox") { model.showInbox(palette: palette) }
            if !shielded {
                Button("Open Shelf", systemImage: "tray.full", action: showShelf)
            }
            Button("Show Claude Outputs") { model.showInbox(palette: palette, filter: .claudeOutputs) }
            Button("Open Downloads") { model.open(file: .downloadsDirectory) }
            Button("Open Screenshots Folder") { model.openScreenshotsFolder() }
            Button("Choose Teaching Folder…") { model.chooseTeachingFolder() }
        }
        .overlay(alignment: .topTrailing) {
            if !shielded, !proof, model.workspaces.showsShelfCount, count > 0 {
                Button(action: showShelf) {
                    HStack(spacing: 3) {
                        Image(systemName: "tray.fill")
                        Text(count > 99 ? "99+" : String(count)).monospacedDigit()
                    }
                    .font(TopBarTypography.font(14, weight: 900))
                    .foregroundStyle(StickerPalette.ink)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(StickerPalette.mint, in: Capsule())
                    .overlay(Capsule().strokeBorder(StickerPalette.ink, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .help("Open Shelf")
                .accessibilityLabel("Open Shelf, \(count) files")
            }
        }
    }
}
