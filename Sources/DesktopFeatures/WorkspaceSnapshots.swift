import Foundation
import DesktopCore

/// Local profiles contain app configuration only. The separate login agent,
/// renewal service, message data, clipboard, notes and user documents stay out.
@MainActor
public final class WorkspaceSnapshots {
    public static let shared = WorkspaceSnapshots(root: URL.applicationSupportDirectory.appendingPathComponent("A-Worthy Desktop"))
    private static let files = ["features.json", "appearance.json", "Workspace layouts.json",
                                "desktop-wallpapers.json", "launcher-photo.json", "lesson.json"]
    static func includes(_ key: String) -> Bool {
        ["LauncherStrip.", "DockOrder.", "Workspace", "A-Worthy.Shitbox."].contains { key.hasPrefix($0) } ||
        ["ShieldLessons", "ShieldMirrors", "ShieldManual", "DockAlwaysShowNames", "DockStacksOff",
         "DockLessonMinutes", "DockTeachingFolder", "DockWebPins", "DesktopMonitorContinuous"].contains(key)
    }
    public struct Item: Codable, Identifiable, Equatable {
        public let id: UUID
        public let created: Date
        public let label: String
        public let automatic: Bool
    }
    private struct Profile: Codable {
        let version: Int
        let item: Item
        let files: [String: Data]
        let preferences: Data
    }
    private let root: URL
    private let defaults: UserDefaults
    private let domain: String
    private let fm = FileManager.default
    private var folder: URL { root.appendingPathComponent("Settings Snapshots", isDirectory: true) }
    private var pending: URL { folder.appendingPathComponent("restore-on-open") }
    private var rollback: URL { folder.appendingPathComponent("recovery") }
    private var applyAppearance: ((Data?) throws -> Void)?
    private var lastSave = Date.distantPast
    public private(set) var notice: String?
    public var pendingID: UUID? { (try? String(contentsOf: pending, encoding: .utf8)).flatMap(UUID.init(uuidString:)) }
    init(root: URL, defaults: UserDefaults = .standard, domain: String = "sg.aworthy.desktop") {
        self.root = root
        self.defaults = defaults
        self.domain = domain
    }

    private func prepare() throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }
    private func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".profile") }
    private func file(_ name: String) throws -> URL {
        guard Self.files.contains(name) else { throw CocoaError(.fileReadCorruptFile) }
        let dest = root.appendingPathComponent(name)
        if let info = try? fm.attributesOfItem(atPath: dest.path),
           info[.type] as? FileAttributeType != .typeRegular { throw CocoaError(.fileReadNoPermission) }
        return dest
    }

    private func read(_ id: UUID) throws -> Profile {
        let entry = try PropertyListDecoder().decode(Profile.self, from: Data(contentsOf: url(id)))
        guard entry.version == 1, entry.item.id == id, Set(entry.files.keys).isSubset(of: Self.files)
        else { throw CocoaError(.fileReadCorruptFile) }
        return entry
    }
    public func list() -> [Item] {
        let names = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return names.compactMap { path -> Item? in
            guard path.pathExtension == "profile", let id = UUID(uuidString: path.deletingPathExtension().lastPathComponent)
            else { return nil }
            return try? read(id).item
        }.sorted { $0.created > $1.created }
    }
    private struct Appearance: Decodable {
        enum Choice: String, Decodable { case system, light, dark }
        let appearance: Choice
        let importedTheme: UUID?
    }
    private func validate(_ values: [String: Data]) throws {
        for data in values.values { _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
        let decoder = JSONDecoder()
        if let data = values["appearance.json"] { _ = try decoder.decode(Appearance.self, from: data) }
        if let data = values["Workspace layouts.json"] { _ = try decoder.decode(WindowProjectSettings.self, from: data) }
        if let data = values["desktop-wallpapers.json"] { _ = try decoder.decode(DesktopWallpapers.self, from: data) }
        if let data = values["features.json"] { try DesktopFeaturesController.validateSnapshot(data) }
    }
    private func capture(_ label: String, automatic: Bool) throws -> Profile {
        var files = [String: Data]()
        for name in Self.files {
            let url = try file(name)
            if fm.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                files[name] = data
            }
        }
        try validate(files)
        let settings = (defaults.persistentDomain(forName: domain) ?? [:]).filter { Self.includes($0.key) }
        let data = try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0)
        return Profile(version: 1, item: Item(id: UUID(), created: Date(), label: label, automatic: automatic),
                       files: files, preferences: data)
    }
    private func persist(_ profile: Profile) throws {
        try prepare()
        let data = try PropertyListEncoder().encode(profile)
        let path = url(profile.item.id)
        try data.write(to: path, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }
    @discardableResult public func save(_ label: String, automatic: Bool = false) throws -> Item {
        let entry = try capture(label, automatic: automatic)
        try persist(entry)
        if automatic {
            lastSave = Date()
            for old in list().filter({ $0.automatic }).dropFirst(6) where old.id != pendingID {
                try? fm.removeItem(at: url(old.id))
            }
        }
        return entry.item
    }
    static func beforeEditing(_ defaults: UserDefaults) {
        guard defaults === UserDefaults.standard, Bundle.main.bundleIdentifier == "sg.aworthy.desktop" else { return }
        shared.checkpoint("Before editing workspaces")
    }
    public func checkpoint(_ label: String = "Before editing settings") {
        guard Date().timeIntervalSince(lastSave) >= 90, !fm.fileExists(atPath: rollback.path) else { return }
        do { try save(label, automatic: true) }
        catch { notice = "Could not create a settings backup." }
    }
    public func remove(_ item: Item) throws {
        guard pendingID != item.id else { throw CocoaError(.fileWriteNoPermission) }
        try fm.removeItem(at: url(item.id))
    }
    public func schedule(_ item: Item?) throws {
        if let item {
            _ = try read(item.id)
            try Data(item.id.uuidString.utf8).write(to: pending, options: .atomic)
        } else if fm.fileExists(atPath: pending.path) { try fm.removeItem(at: pending) }
    }
    private func install(_ entry: Profile) throws {
        guard let keys = try PropertyListSerialization.propertyList(from: entry.preferences, format: nil) as? [String: Any],
              keys.keys.allSatisfy(Self.includes) else { throw CocoaError(.fileReadCorruptFile) }
        try validate(entry.files)
        for name in Self.files {
            let dest = try file(name)
            let existing = fm.fileExists(atPath: dest.path) ? try Data(contentsOf: dest) : nil
            var incoming = entry.files[name]
            guard existing != incoming else { continue }
            if name == "features.json" {
                incoming = try DesktopFeaturesController.snapshotPreferences(incoming, preserving: existing)
            }
            if name == "desktop-wallpapers.json" {
                incoming = try Self.selectedPictures(incoming, keeping: existing)
            }
            if name == "appearance.json", let applyAppearance {
                try applyAppearance(incoming)
                continue
            }
            if let data = incoming { try data.write(to: dest, options: .atomic) }
            else if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        }
        let existing = defaults.persistentDomain(forName: domain) ?? [:]
        for key in existing.keys where Self.includes(key) && keys[key] == nil { defaults.removeObject(forKey: key) }
        for (key, value) in keys { defaults.set(value, forKey: key) }
        guard defaults.synchronize() else { throw CocoaError(.fileWriteUnknown) }
    }

    static func selectedPictures(_ incoming: Data?, keeping existing: Data?) throws -> Data {
        var live = try existing.map { try JSONDecoder().decode(DesktopWallpapers.self, from: $0) } ?? DesktopWallpapers()
        let saved = try incoming.map { try JSONDecoder().decode(DesktopWallpapers.self, from: $0) } ?? DesktopWallpapers()
        for n in DesktopWallpapers.numbers { live.setPicture(saved.picture(for: n), for: n) }
        live.enabled = saved.enabled
        return try JSONEncoder().encode(live)
    }

    /// Run before any live controllers read preferences. Restore is one-shot.
    /// An interrupted transaction always uses its pre-restore checkpoint first.
    public func launch(applyAppearance: ((Data?) throws -> Void)? = nil) {
        self.applyAppearance = applyAppearance
        defer { self.applyAppearance = nil }
        do {
            try prepare()
            if fm.fileExists(atPath: rollback.path) {
                try recover()
                notice = "Recovered your settings after an interrupted restore."
            } else if let pendingID {
                let desired = try read(pendingID)
                try validate(desired.files)
                let before = try save("Before restore", automatic: true)
                try Data(before.id.uuidString.utf8).write(to: rollback, options: .atomic)
                do {
                    try schedule(nil)
                    try install(desired)
                    try fm.removeItem(at: rollback)
                    notice = "Restored " + desired.item.label
                } catch {
                    try recover()
                    notice = "Restore failed. Your previous settings were recovered."
                }
            } else if !list().contains(where: { $0.label == "Before 0.5" }) {
                try save("Before 0.5")
            }
        } catch { notice = "Check the settings snapshot folder before restoring." }
    }
    private func recover() throws {
        guard let id = UUID(uuidString: try String(contentsOf: rollback, encoding: .utf8)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try schedule(nil)
        try install(read(id))
        try fm.removeItem(at: rollback)
    }
}
