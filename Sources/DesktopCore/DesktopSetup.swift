// Platform-neutral rules for the Set up page. The page only turns features on, so a user can
// open it again later without losing anything. Turning features off stays with each feature's
// own switch and with Restore.

public struct DesktopSetup: Equatable, Sendable {
    public enum Feature: String, CaseIterable, Identifiable, Sendable {
        case dock, topBar, lessons, wallpapers

        public var id: Self { self }

        public var title: String {
            switch self {
            case .dock: "A-Worthy dock"
            case .topBar: "A-Worthy top bar"
            case .lessons: "Lessons and reminders"
            case .wallpapers: "A picture for each desktop"
            }
        }
    }

    /// Why a feature cannot be turned on yet.
    public enum Blocker: Equatable, Sendable {
        case noPictureChosen, themedWallpaperApplied
    }

    /// What is on now, and what the pictures need before they can be.
    public struct State: Equatable, Sendable {
        public var on: Set<Feature>
        public var hasPicture: Bool
        public var hasThemedWallpaper: Bool

        public init(on: Set<Feature> = [], hasPicture: Bool = false, hasThemedWallpaper: Bool = false) {
            self.on = on
            self.hasPicture = hasPicture
            self.hasThemedWallpaper = hasThemedWallpaper
        }
    }

    /// The features the user has ticked. Everything starts ticked.
    public var selected = Set(Feature.allCases)

    public init() {}

    public static func blocker(for feature: Feature, in state: State) -> Blocker? {
        guard feature == .wallpapers, !state.on.contains(feature) else { return nil }
        // The single themed wallpaper and the separate pictures would overwrite each other.
        if state.hasThemedWallpaper { return .themedWallpaperApplied }
        return state.hasPicture ? nil : .noPictureChosen
    }

    /// The ticked features that are off and ready to turn on, in the order the page lists them.
    public func changes(from state: State) -> [Feature] {
        Feature.allCases.filter {
            selected.contains($0) && !state.on.contains($0) && Self.blocker(for: $0, in: state) == nil
        }
    }
}
