/// Identifies one build of the app, so the user can tell two copies apart.
public struct AppVersion: Equatable, Sendable {
    /// The Info.plist key that `scripts/package-app.sh` fills with the Git commit.
    public static let commitKey = "AWorthyCommit"

    public let number: String
    public let build: String?
    public let commit: String?

    /// Nil when the app runs without a bundle, as it does under `swift run`.
    public init?(info: [String: Any]) {
        guard let number = info["CFBundleShortVersionString"] as? String, !number.isEmpty else { return nil }
        self.number = number
        build = info["CFBundleVersion"] as? String
        commit = info[Self.commitKey] as? String
    }

    /// For the sidebar, such as "Version 0.3.0 (14)".
    public var label: String { "Version " + number + (build.map { " (\($0))" } ?? "") }

    /// For the Set up page, such as "Version 0.3.0 (14), commit 73d5424".
    public var detail: String { label + (commit.map { ", commit \($0)" } ?? "") }
}
