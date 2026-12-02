import Foundation

/// The A-Worthy dock's contents: the apps and folders pinned in the macOS Dock, each A-Worthy shortcut
/// standing in for the real app it opens, then any other running apps, then folders and the Bin.
public enum DockLayout {
    /// Something pinned in the macOS Dock.
    public struct Pin: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case application, folder }
        public let url: URL
        public let name: String
        public let kind: Kind

        public init(url: URL, name: String, kind: Kind) {
            self.url = url
            self.name = name
            self.kind = kind
        }
    }

    /// A pinned app, with the bundle identifier of the app it really opens.
    public struct PinnedApp: Equatable, Sendable {
        public let pin: Pin
        /// The real app behind an A-Worthy shortcut, or the app itself.
        public let targetBundleID: String?
        /// A-Worthy shortcuts can stand for an action instead of an app, such as "open-trash".
        public let action: String?

        public init(pin: Pin, targetBundleID: String?, action: String? = nil) {
            self.pin = pin
            self.targetBundleID = targetBundleID
            self.action = action
        }
    }

    public struct Running: Equatable, Sendable {
        public let bundleID: String
        public let name: String
        public let url: URL?

        public init(bundleID: String, name: String, url: URL?) {
            self.bundleID = bundleID
            self.name = name
            self.url = url
        }
    }

    public enum Entry: Equatable, Sendable, Identifiable {
        case pinned(PinnedApp, running: Bool)
        case running(Running)

        public var id: String {
            switch self {
            case .pinned(let app, _): "pin:" + app.pin.url.path
            case .running(let app): "run:" + app.bundleID
            }
        }
    }

    /// Pinned apps in Dock order with running dots, then running apps that nothing pinned stands for.
    /// Apps listed in `hidden` (such as A-Worthy Desktop itself) never appear as extras.
    public static func entries(pinned: [PinnedApp], running: [Running], hidden: Set<String> = [])
        -> (pinned: [Entry], extras: [Entry]) {
        let runningIDs = Set(running.map(\.bundleID))
        let covered = Set(pinned.compactMap(\.targetBundleID))
        let pinnedEntries = pinned.map { Entry.pinned($0, running: $0.targetBundleID.map(runningIDs.contains) ?? false) }
        var seen = Set<String>()
        let extras = running.filter { !covered.contains($0.bundleID) && !hidden.contains($0.bundleID) && seen.insert($0.bundleID).inserted }
            .map(Entry.running)
        return (pinnedEntries, extras)
    }

    /// Reads the macOS Dock's `persistent-apps` or `persistent-others` list.
    public static func pins(fromDockTiles tiles: [[String: Any]], kind: Pin.Kind) -> [Pin] {
        tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any],
                  let file = data["file-data"] as? [String: Any],
                  let address = file["_CFURLString"] as? String,
                  let url = URL(string: address), url.isFileURL else { return nil }
            let name = data["file-label"] as? String ?? url.deletingPathExtension().lastPathComponent
            return Pin(url: url.standardizedFileURL, name: name, kind: kind)
        }
    }

    /// Short captions for apps whose full names do not fit under an icon.
    public static let shortNames = ["A Worthy Learning Platform": "LMS", "A-Worthy LMS": "LMS",
                                    "A-Worthy's Lure Master": "Lure Master", "System Settings": "Settings",
                                    "Google Chrome": "Chrome", "A-Worthy Desktop": "A-Worthy"]

    /// Whether an app's own icon already has its caption drawn in: the A-Worthy shortcut apps and
    /// A-Worthy Desktop itself do; every other app gets a caption added by the dock.
    public static func hasBuiltInCaption(bundleID: String?) -> Bool {
        bundleID?.hasPrefix("sg.aworthy.desktop") == true
    }

    /// The caption under an icon: short names where they exist, otherwise an A-Worthy shortcut's name
    /// without its "A-Worthy " prefix, so "A-Worthy Google Chrome" reads "Chrome" and "A-Worthy Desktop" "A-Worthy".
    public static func label(for name: String) -> String {
        if let short = shortNames[name] { return short }
        let prefix = "A-Worthy "
        guard name.hasPrefix(prefix) else { return name }
        let rest = String(name.dropFirst(prefix.count))
        return shortNames[rest] ?? rest
    }

    // MARK: Editing pinned items

    private static func path(of tile: [String: Any]) -> String? {
        guard let data = tile["tile-data"] as? [String: Any], let file = data["file-data"] as? [String: Any],
              let address = file["_CFURLString"] as? String, let url = URL(string: address) else { return nil }
        return url.standardizedFileURL.path
    }

    /// The Dock's items without the one at `url`.
    public static func removing(_ url: URL, from tiles: [[String: Any]]) -> [[String: Any]] {
        let target = url.standardizedFileURL.path
        return tiles.filter { path(of: $0) != target }
    }

    /// The Dock's items with an app added, just before the A-Worthy Bin when there is one, or at the end.
    /// An app already pinned is left where it is.
    public static func adding(_ url: URL, name: String, bundleID: String?, to tiles: [[String: Any]]) -> [[String: Any]] {
        let target = url.standardizedFileURL
        guard !tiles.contains(where: { path(of: $0) == target.path }) else { return tiles }
        var data: [String: Any] = ["file-label": name, "file-type": 41,
                                   "file-data": ["_CFURLString": target.absoluteString, "_CFURLStringType": 15]]
        if let bundleID { data["bundle-identifier"] = bundleID }
        let tile: [String: Any] = ["tile-type": "file-tile", "tile-data": data]
        var result = tiles
        let bin = tiles.firstIndex { ($0["tile-data"] as? [String: Any])?["file-label"] as? String == "A-Worthy Bin" }
        result.insert(tile, at: bin ?? tiles.count)
        return result
    }
}
