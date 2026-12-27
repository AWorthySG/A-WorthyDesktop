import Foundation
import Synchronization

/// A shared percentage above existing per-surface sizes. Clip invalid preferences
/// so that a mistake in a restored profile cannot make the controls inaccessible.
public enum DesktopReadability {
    public static let key = "WorkspaceReadingPercent"
    private static let value = Atomic<Int>(100)
    public static func bounded(_ percent: Int) -> Int { min(120, max(100, percent)) }
    public static var factor: CGFloat { CGFloat(value.load(ordering: .relaxed)) / 100 }
    public static func load(from defaults: UserDefaults = .standard) {
        value.store(bounded(defaults.integer(forKey: key)), ordering: .relaxed)
    }
    public static func set(_ percent: Int) {
        UserDefaults.standard.set(bounded(percent), forKey: key)
        load()
    }
}
