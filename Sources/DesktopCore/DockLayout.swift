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

    /// The label under an icon: an A-Worthy shortcut's name without its "A-Worthy " prefix, so
    /// "A-Worthy Google Chrome" reads "Google Chrome", but "A-Worthy Desktop" stays as it is.
    public static func label(for name: String) -> String {
        let prefix = "A-Worthy "
        let rest = String(name.dropFirst(prefix.count))
        guard name.hasPrefix(prefix), !["Desktop", "Adventure", "Whiteboard", "LMS", "Bin"].contains(rest) else { return name }
        return rest
    }
}
