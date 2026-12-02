import Foundation

/// Files screenshots and screen recordings off the desktop into Pictures › Screenshots, one folder per month.
public enum DesktopTidy {
    /// Name prefixes macOS and common capture tools give screenshots and screen recordings.
    public static let capturePrefixes = ["Screenshot ", "Screen Shot ", "Screen Recording ", "CleanShot "]
    /// Captures this recent stay put, so one being pasted or annotated right now is not whisked away.
    public static let keepRecent: TimeInterval = 10 * 60

    public static func isCapture(_ name: String) -> Bool {
        capturePrefixes.contains { name.hasPrefix($0) } && !name.hasPrefix(".")
    }

    /// The month folder for a capture, such as "2026-12".
    public static func monthFolder(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// A name not already in `taken`: "Screenshot.png", then "Screenshot 2.png", "Screenshot 3.png".
    public static func uniqueName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        for number in 2... {
            let candidate = "\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)")
            if !taken.contains(candidate) { return candidate }
        }
        return name
    }

    public struct Move: Equatable, Sendable {
        public let name: String
        public let folder: String

        public init(name: String, folder: String) {
            self.name = name
            self.folder = folder
        }
    }

    /// Which desktop items to move and where, oldest first.
    public static func plan(_ items: [(name: String, created: Date)], now: Date = Date(),
                            calendar: Calendar = .current) -> [Move] {
        items.filter { isCapture($0.name) && now.timeIntervalSince($0.created) >= keepRecent }
            .sorted { $0.created < $1.created }
            .map { Move(name: $0.name, folder: monthFolder(for: $0.created, calendar: calendar)) }
    }
}
