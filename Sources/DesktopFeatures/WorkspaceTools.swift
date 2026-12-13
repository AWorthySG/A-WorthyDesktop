import AppKit
import DesktopCore
import SwiftUI

extension DockModel {
    /// Preserve the original launchers and their icon art. Missing regular pins are resolved
    /// independently so changing a layout never writes to the system Dock or its backup.
    func refreshWorkspaceApps(_ pins: [DockLayout.PinnedApp]) {
        var tools: [WorkspaceTool: DockLayout.PinnedApp] = [:]
        for tool in WorkspaceTool.allCases where !tool.bundleIDs.isEmpty {
            // Launch Services may return an older copy on a mounted installer.
            if tool == .claudeDuet, let app = Self.installedDuet() {
                let pin = DockLayout.Pin(url: app, name: tool.rawValue, kind: .application)
                tools[tool] = .init(pin: pin, targetBundleID: Bundle(url: app)?.bundleIdentifier)
                continue
            }
            if let match = pins.first(where: { pin in
                pin.action == nil && tool.bundleIDs.contains(pin.targetBundleID ?? "")
                    && FileManager.default.fileExists(atPath: pin.pin.url.path)
            }) {
                tools[tool] = match
                continue
            }
            let names = tool == .whiteboard ? ["A Worthy Whiteboard", "A-Worthy Whiteboard"] : []
            if let app = QuickApps.applicationURL(bundleIDs: tool.bundleIDs, chromeAppNames: names) {
                let pin = DockLayout.Pin(url: app, name: tool.rawValue, kind: .application)
                tools[tool] = .init(pin: pin, targetBundleID: Bundle(url: app)?.bundleIdentifier)
            }
        }
        workspaceApps = tools
    }

    private static func installedDuet() -> URL? {
        let folders = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        return folders.map { $0.appending(path: "Claude Duet.app", directoryHint: .isDirectory) }
            .first { WorkspaceTool.claudeDuet.bundleIDs.contains(Bundle(url: $0)?.bundleIdentifier ?? "") }
    }

    func workspaceEntry(_ tool: WorkspaceTool) -> DockLayout.Entry? {
        guard let app = workspaceApps[tool] else { return nil }
        return .pinned(app, running: runningIDs.contains(app.targetBundleID ?? ""))
    }

    /// The saved personal lesson setup predates the current teaching-folder preference.
    static func savedClassFolder(at config: URL) -> URL? {
        struct Lesson: Decodable { let classFolder: String }
        guard let raw = try? JSONDecoder().decode(Lesson.self, from: Data(contentsOf: config)).classFolder else { return nil }
        let url = raw.hasPrefix("/") ? URL(fileURLWithPath: raw, isDirectory: true) : URL(string: raw)
        guard let url, url.isFileURL, (url.host ?? "").isEmpty,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return url
    }

    var materialsFolder: URL? { teachingFolder ?? savedMaterials }

    func showInbox(palette: DesktopFeaturesPalette, filter: InboxFile.Filter = .all) {
        moreOpen = false
        inbox.show(student: lessonStudentFolder ?? lessonFolderProvider?(), materials: materialsFolder,
                   palette: palette, filter: filter)
    }

    func workspaceImage(_ tool: WorkspaceTool, dark: Bool) -> NSImage {
        if let sticker = DockStickers.shared[tool.rawValue] { return sticker }
        switch tool {
        case .whiteboard: return AWorthyIcon.image(.whiteboard, dark: dark)
        case .codex: return AWorthyIcon.image(.code, dark: dark)
        case .github: return AWorthyIcon.image(.branch, dark: dark)
        default: break
        }
        let key: String? = switch tool {
        case .classFolder: "classes_groups"
        case .calculator: "mathematics"
        case .reminders: "topic_checklist"
        case .drive: "resource_library"
        default: nil
        }
        if let key, let root = Bundle.main.resourceURL {
            let url = root.appending(path: "Theme/assets/mascot-" + key + ".webp")
            if let image = workspaceArtwork[url] { return image }
            if let image = NSImage(contentsOf: url) {
                workspaceArtwork[url] = image
                return image
            }
        }
        if tool == .chatGPT, let wrapper = workspaceEntry(.codex), wrapper.caption == "ChatGPT" {
            return icon(for: wrapper)
        }
        if let entry = workspaceEntry(tool) { return icon(for: entry) }
        if let web = tool.website { return WebIcons.saved(web) ?? WebIcons.placeholder(web) }
        return AWorthyIcon.image(.school, dark: dark)
    }
}

private struct WorkspaceSizeKey: EnvironmentKey {
    static let defaultValue: DockReadingSize? = nil
}

private struct DockProofKey: EnvironmentKey {
    static let defaultValue = false
}

private struct WorkspaceZoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.1
}

extension EnvironmentValues {
    var dockProof: Bool {
        get { self[DockProofKey.self] }
        set { self[DockProofKey.self] = newValue }
    }
    var workspaceZoom: CGFloat {
        get { self[WorkspaceZoomKey.self] }
        set { self[WorkspaceZoomKey.self] = newValue }
    }
    var workspaceSize: DockReadingSize? {
        get { self[WorkspaceSizeKey.self] }
        set { self[WorkspaceSizeKey.self] = newValue }
    }
}
