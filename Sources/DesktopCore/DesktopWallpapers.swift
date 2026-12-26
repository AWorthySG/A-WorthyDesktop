import Foundation

// Platform-neutral rules for giving desktops 1 to 3 their own picture.
// The AppKit code in DesktopIntegrations reads and sets the picture. These rules decide what it
// should do, so they run in tests on any platform.

/// The pictures chosen for the three workspace desktops, and what each desktop showed before.
public struct DesktopWallpapers: Codable, Equatable, Sendable {
    /// The picture a desktop showed before A-Worthy first changed it.
    public struct Original: Codable, Equatable, Sendable {
        /// Where macOS read the picture from.
        public var path: String
        /// A copy A-Worthy keeps in case the file at `path` moves or changes.
        public var copy: String?
        /// The encoded scaling, clipping and fill colour that went with the picture.
        public var options: Data?

        public init(path: String, copy: String? = nil, options: Data? = nil) {
            self.path = path
            self.copy = copy
            self.options = options
        }
    }

    public struct Desktop: Codable, Equatable, Sendable {
        /// The picture the user chose for this desktop.
        public var picture: String?
        /// The picture A-Worthy last put on this desktop.
        public var applied: String?
        public var original: Original?

        public init() {}
    }

    /// What to do with the picture of the desktop the user has just opened.
    public enum Step: Equatable, Sendable {
        case leave
        case show(String)
        case putBack(Original)
    }

    /// The Mission Control numbers that have a workspace layout.
    public static let numbers = 1...3

    public var enabled = false
    public private(set) var desktops = [Desktop](repeating: Desktop(), count: DesktopWallpapers.numbers.count)

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        let saved = try values.decode([Desktop].self, forKey: .desktops)
        guard saved.count == Self.numbers.count else {
            throw DecodingError.dataCorruptedError(forKey: .desktops, in: values,
                                                   debugDescription: "Expected one entry for each workspace desktop.")
        }
        desktops = saved
    }

    public func picture(for desktop: Int) -> String? {
        Self.numbers.contains(desktop) ? desktops[desktop - 1].picture : nil
    }

    public mutating func setPicture(_ path: String?, for desktop: Int) {
        guard Self.numbers.contains(desktop) else { return }
        desktops[desktop - 1].picture = path
    }

    /// Whether A-Worthy is keeping an earlier picture for any desktop.
    public var hasChanges: Bool { desktops.contains { $0.original != nil } }

    /// Desktops that get their earlier picture back the next time the user opens them.
    public var awaitingReturn: [Int] {
        Self.numbers.filter { desktops[$0 - 1].original != nil && !manages($0) }
    }

    /// Other desktops, an unknown desktop and a desktop without a chosen picture are left alone.
    public func step(desktop: Int?, showing: String?) -> Step {
        guard let desktop, Self.numbers.contains(desktop) else { return .leave }
        let entry = desktops[desktop - 1]
        if enabled, let picture = entry.picture {
            return showing == picture ? .leave : .show(picture)
        }
        // Put the earlier picture back only while the desktop still shows the one A-Worthy set.
        if let original = entry.original, let applied = entry.applied, showing == applied {
            return .putBack(original)
        }
        return .leave
    }

    /// Whether `showing` has to be kept before A-Worthy replaces it. A picture the user set by
    /// hand since the last visit becomes the one to put back.
    public func needsBackup(desktop: Int, showing: String?) -> Bool {
        guard Self.numbers.contains(desktop) else { return false }
        let entry = desktops[desktop - 1]
        return entry.original == nil || showing != entry.applied
    }

    /// Call before `show` changes the picture, so an interrupted change can still be undone,
    /// and after `putBack` succeeds. For `leave`, pass the picture the desktop shows now.
    public mutating func record(_ step: Step, desktop: Int, showing: String?, backup: Original? = nil) {
        guard Self.numbers.contains(desktop) else { return }
        var entry = desktops[desktop - 1]
        switch step {
        case let .show(picture):
            if let backup, needsBackup(desktop: desktop, showing: showing) { entry.original = backup }
            entry.applied = picture
        case .putBack:
            entry.original = nil
            entry.applied = nil
        case .leave:
            // The user has chosen another picture by hand, so nothing is left to put back.
            if !manages(desktop), entry.original != nil, showing != entry.applied {
                entry.original = nil
                entry.applied = nil
            }
        }
        desktops[desktop - 1] = entry
    }

    private func manages(_ desktop: Int) -> Bool {
        enabled && desktops[desktop - 1].picture != nil
    }
}
