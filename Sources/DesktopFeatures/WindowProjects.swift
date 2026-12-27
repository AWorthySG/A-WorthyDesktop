import AppKit
import DesktopCore

struct WindowProjectTarget: Codable, Hashable, Sendable {
    enum Kind: String, Codable { case app, folder, website }
    let kind: Kind
    let url: URL
    let bundle: String?

    static func website(_ text: String) -> Self? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.scheme?.lowercased() == "https" ||
                (url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)) else { return nil }
        return Self(kind: .website, url: url, bundle: nil)
    }

    static func local(_ url: URL) -> Self? {
        guard url.isFileURL, (url.host ?? "").isEmpty else { return nil }
        if let bundle = LauncherEntry.applicationIdentifier(url) {
            return Self(kind: .app, url: url, bundle: bundle)
        }
        guard let props = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              props.isDirectory == true, props.isPackage != true else { return nil }
        return Self(kind: .folder, url: url, bundle: nil)
    }

    var title: String {
        switch kind {
        case .app: url.deletingPathExtension().lastPathComponent
        case .folder: url.lastPathComponent
        case .website: (url.host ?? "") + (url.path == "/" ? "" : url.path)
        }
    }

    @MainActor func open() async -> Bool {
        switch kind {
        case .website:
            return Self.website(url.absoluteString) == self && NSWorkspace.shared.open(url)
        case .app:
            guard let bundle else { return false }
            let resolved = Self.local(url) == self ? url : NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            guard let resolved, LauncherEntry.applicationIdentifier(resolved) == bundle else { return false }
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            return (try? await NSWorkspace.shared.openApplication(at: resolved, configuration: options)) != nil
        case .folder:
            return Self.local(url) == self && NSWorkspace.shared.open(url)
        }
    }
}

struct NamedWindowProject: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var targets: [WindowProjectTarget] = []
    var layout: [SavedWindow] = []

    @MainActor static func templates() -> [Self] {
        let options = [
            ("SingaporeScape", "Adventure", "https://adventure.a-worthy.com/"),
            ("Lure Master", "Lure Master", "https://luremaster.a-worthy.com/"),
            ("LMS", "LMS", "https://lms.a-worthy.com/"),
            ("Whiteboard", "Whiteboard", "https://whiteboard.a-worthy.com/")
        ]
        return options.map { name, shortcut, fallback in
            var project = Self(name: name)
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex"),
               let app = WindowProjectTarget.local(url) { project.targets.append(app) }
            let app = QuickApps.catalogue.first { $0.name == shortcut }
                .flatMap { QuickApps.resolve($0.name, $0.target) }
                .flatMap { WindowProjectTarget.local($0.url) }
            if let target = app ?? WindowProjectTarget.website(fallback) { project.targets.append(target) }
            return project
        }
    }
}

struct WindowProjectSettings: Codable, Equatable, Sendable {
    var projects: [NamedWindowProject] = []
    var layouts: [Int: [SavedWindow]] = [:]
    var excluded: [String: String] = [:]
    var onlyNew = true
    var useSizes = false

    func valid(_ project: NamedWindowProject) -> Bool {
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !project.targets.isEmpty && !projects.contains {
            $0.id != project.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }

    func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// Only window numbers live in this process. Event-driven fitting does not
/// subscribe to move or resize actions and never follows the mouse.
struct NewWindowPolicy {
    private var seen: Set<Int>?

    mutating func start(existing: @autoclosure () -> Set<Int>) {
        if seen == nil { seen = existing() }
    }

    mutating func allow(_ id: Int?, onlyNew: Bool) -> Bool {
        guard let id else { return !onlyNew }
        let new = seen?.insert(id).inserted == true
        return new || !onlyNew
    }
}

@MainActor
public enum DesktopProjects {
    public static var names: [String] {
        DesktopPrivacy.active ? [] : WindowProjectManager.shared.settings.projects.map(\.name)
    }
    @discardableResult public static func resume(_ name: String) -> Bool {
        guard !DesktopPrivacy.active, let project = WindowProjectManager.shared.settings.projects.first(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else { return false }
        return WindowProjectManager.shared.resume(project)
    }
    public static func arrange() { WindowProjectManager.shared.arrange() }
    public static func saveLayout() { WindowProjectManager.shared.saveLayout() }
    public static func restoreLayout() { WindowProjectManager.shared.restoreLayout() }
}

@MainActor
final class WindowProjectManager: ObservableObject {
    static let shared = WindowProjectManager()
    private let file = URL.applicationSupportDirectory.appending(path: "A-Worthy Desktop/Workspace layouts.json")
    @Published private(set) var settings = WindowProjectSettings()
    @Published private(set) var busy = false
    @Published var message = ""
    private var launcher: CGRect?
    private var savedIDs: [Int: [Int]] = [:]
    private var policy = NewWindowPolicy()
    private var arranging = false

    private init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(WindowProjectSettings.self, from: data) {
            settings = saved
        } else {
            settings.projects = NamedWindowProject.templates()
        }
    }

    @discardableResult func edit(_ action: (inout WindowProjectSettings) -> Void) -> Bool {
        var change = settings
        action(&change)
        do {
            if Bundle.main.bundleIdentifier == "sg.aworthy.desktop" { WorkspaceSnapshots.shared.checkpoint("Before editing layouts") }
            try change.save(to: file)
            settings = change
            message = ""
            return true
        } catch {
            message = "Could not save your window settings."
            return false
        }
    }

    func setLauncher(_ frame: CGRect?) { launcher = frame }
    func beginPlacement() { policy.start(existing: DesktopWindow.allIDs()) }
    func excluded(_ bundle: String?) -> Bool { settings.excluded[bundle ?? ""] != nil }
    func permits(bundle: String?, id: Int?) -> Bool {
        !arranging && !excluded(bundle) && policy.allow(id, onlyNew: settings.onlyNew)
    }

    func fit(window: CGRect, bundle: String?, id: Int?, layout: LauncherWindowLayout) -> CGRect? {
        guard permits(bundle: bundle, id: id) else { return nil }
        if settings.onlyNew, settings.useSizes, let bundle, let space = current(),
           space.display == layout.display,
           let saved = settings.layouts[space.desktop]?.first(where: { $0.bundle == bundle }) {
            let size = saved.frame(in: space.area).size
            return CGRect(x: max(space.area.minX, min(window.minX, space.area.maxX - size.width)),
                          y: max(space.area.minY, min(window.maxY, space.area.maxY) - size.height),
                          width: size.width, height: size.height)
        }
        return layout.frame(for: window, resizable: true)
    }

    func current() -> WindowArea? {
        guard !DesktopPanelVisibility.shouldHide(for: NSApp.currentSystemPresentationOptions),
              !DesktopSpaceObserver.hasVisibleFullScreen(), let screen = NSScreen.screens.first else { return nil }
        return WindowArea(desktop: DesktopSpaceObserver.currentDesktop(), mainTop: screen.frame.maxY,
                          display: screen.frame, visible: screen.visibleFrame, launcher: launcher)
    }

    func visible(in space: WindowArea) -> [DesktopWindow] {
        DesktopWindow.visible(mainTop: space.mainTop, display: space.display, excluding: Set(settings.excluded.keys))
    }

    private func area() -> WindowArea? {
        guard let space = current() else {
            message = "Wait for an ordinary desktop on the main screen."
            return nil
        }
        return space
    }

    func saveLayout() {
        guard !busy, let space = area() else { return }
        let windows = visible(in: space)
        guard !windows.isEmpty else { message = "Open a window on this desktop first."; return }
        if edit({ $0.layouts[space.desktop] = windows.map { SavedWindow($0, in: space.area) } }) {
            savedIDs[space.desktop] = windows.map(\.id)
            message = "Saved \(windows.count) window positions on Desktop \(space.desktop)."
        }
    }

    func capture(for targets: [WindowProjectTarget]) -> [SavedWindow] {
        guard let space = area() else { return [] }
        let bundles = Set(targets.compactMap(\.bundle))
        let layout = visible(in: space).filter { bundles.contains($0.bundle) }.map { SavedWindow($0, in: space.area) }
        message = layout.isEmpty ? "Open a selected app on this desktop before capturing." : ""
        return layout
    }

    func snap(_ window: DesktopWindow, to target: CGRect, on space: WindowArea) {
        guard !busy, space.area.contains(target), current()?.desktop == space.desktop,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { return }
        run { await self.apply([(window, target)], space: space) }
    }

    func arrange() {
        guard !busy, let space = area() else { return }
        let pair = Array(visible(in: space).prefix(2))
        guard pair.count == 2 else { message = "Open two eligible windows on this desktop."; return }
        run { await self.apply(Array(zip(pair, space.halves)), space: space, split: true) }
    }

    func restoreLayout() {
        guard !busy, let space = area() else { return }
        let plan = space.restore(settings.layouts[space.desktop] ?? [], to: visible(in: space), ids: savedIDs[space.desktop] ?? [])
        guard !plan.isEmpty else { message = "No saved windows match this desktop."; return }
        run { await self.apply(plan, space: space) }
    }

    @discardableResult func resume(_ project: NamedWindowProject) -> Bool {
        guard !busy, !DesktopPrivacy.active else { return false }
        let previous = current()
        run {
            var opened = 0
            for target in project.targets {
                guard !DesktopPrivacy.active else { self.message = "Paused for classroom privacy."; return }
                if await target.open() { opened += 1 }
            }
            let status = "Opened \(opened) of \(project.targets.count) items."
            self.message = status
            guard !project.layout.isEmpty, let previous else { return }
            // If opening an app changed Spaces, don't touch windows there.
            try? await Task.sleep(for: .milliseconds(950))
            guard self.current()?.desktop == previous.desktop, !DesktopPrivacy.active else { return }
            let bundles = Set(project.targets.compactMap(\.bundle))
            let plan = previous.restore(project.layout.filter { bundles.contains($0.bundle) }, to: self.visible(in: previous))
            if !plan.isEmpty { await self.apply(plan, space: previous) }
            else { self.message = "No matching windows to restore." }
            self.message = status + " " + self.message
        }
        return true
    }

    private func run(_ operation: @escaping @MainActor () async -> Void) {
        busy = true
        message = "Working…"
        Task {
            defer { busy = false }
            await operation()
        }
    }

    private func apply(_ plan: [(DesktopWindow, CGRect)], space: WindowArea, split: Bool = false) async {
        guard DockBadgeReader.isAllowed else {
            message = "Window placement needs Accessibility access for A-Worthy Desktop."
            return
        }
        arranging = true
        defer { arranging = false }
        var applied = 0
        for (window, target) in plan {
            guard current()?.desktop == space.desktop, !excluded(window.bundle),
                  NSEvent.pressedMouseButtons == 0 else { break }
            let access = FrontWindowAccess(pid: window.pid, changed: {})
            if await access.apply(window, target: target, mainTop: space.mainTop) { applied += 1 }
            else if split { break }
        }
        // Recover the first window if the other app refused its half.
        if split, applied == 1, let (first, moved) = plan.first, current()?.desktop == space.desktop,
           NSEvent.pressedMouseButtons == 0, !excluded(first.bundle),
           let existing = visible(in: space).first(where: { $0.id == first.id && $0.frame.matches(moved) }) {
            let access = FrontWindowAccess(pid: existing.pid, changed: {})
            if await access.apply(existing, target: first.frame, mainTop: space.mainTop) { applied = 0 }
        }
        message = applied == plan.count ? "Arranged \(applied) windows."
            : "Arranged \(applied) of \(plan.count) windows. Some apps limit window sizing."
    }
}
