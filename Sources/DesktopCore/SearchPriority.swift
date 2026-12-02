import Foundation

// How the launcher's Spotlight search adapts to the way it is used: it learns which result is
// opened for a search, hides developer and system clutter, favours teaching material, and puts
// the current lesson's student folder first.

/// Remembers which result was opened for each search, so it can become the Top Hit next time.
/// Stored only on this Mac.
public struct LearnedChoices: Codable, Equatable, Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        public var count: Int
        public var last: Date
    }

    /// Search text, normalised, to the results opened for it, keyed by result identifier.
    public private(set) var choices: [String: [String: Choice]] = [:]

    public static let maximumSearches = 300
    public static let maximumResultsPerSearch = 8

    public init() {}

    public static func normalized(_ query: String) -> String {
        query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    public mutating func record(query: String, resultID: String, at date: Date = Date()) {
        let key = Self.normalized(query)
        guard key.count >= 2 else { return }
        var results = choices[key] ?? [:]
        var choice = results[resultID] ?? Choice(count: 0, last: date)
        choice.count += 1
        choice.last = date
        results[resultID] = choice
        if results.count > Self.maximumResultsPerSearch,
           let oldest = results.min(by: { $0.value.last < $1.value.last })?.key {
            results.removeValue(forKey: oldest)
        }
        choices[key] = results
        if choices.count > Self.maximumSearches,
           let stalest = choices.min(by: { ($0.value.values.map(\.last).max() ?? .distantPast)
                                            < ($1.value.values.map(\.last).max() ?? .distantPast) })?.key {
            choices.removeValue(forKey: stalest)
        }
    }

    /// Extra score for a result: up to 3 bands for a result opened often and lately for this search,
    /// or for a search this one is the start of ("ec" while typing "econ"). Fades with a 30-day half-life.
    public func boost(query: String, resultID: String, now: Date = Date()) -> Double {
        let key = Self.normalized(query)
        guard key.count >= 2 else { return 0 }
        var best = 0.0
        for (search, results) in choices where search == key || search.hasPrefix(key) {
            guard let choice = results[resultID] else { continue }
            let days = max(0, now.timeIntervalSince(choice.last)) / 86_400
            let strength = min(3, 1.5 + 0.75 * log2(Double(choice.count))) * pow(0.5, days / 30)
            best = max(best, search == key ? strength : strength * 0.8)
        }
        return best
    }
}

/// Results the search leaves out: developer folders, build output, code files and macOS's own parts.
public enum SearchNoise {
    /// Folders under the home folder whose contents are work files, not teaching material.
    public static let hiddenHomeFolders = ["Developer/", "Documents/Codex/"]
    /// Folder names that only hold generated or downloaded files.
    public static let buildFolders: Set<String> = ["node_modules", ".build", "build", "DerivedData", "dist", "Pods",
                                                   "vendor", ".git", "__pycache__", "venv", ".venv", "target", "src",
                                                   ".next", ".svelte-kit", "coverage"]
    public static let codeExtensions: Set<String> = ["swift", "js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "rb", "go",
                                                      "rs", "c", "h", "m", "mm", "cpp", "hpp", "java", "kt", "sh", "zsh",
                                                      "json", "yml", "yaml", "toml", "lock", "plist", "xcconfig",
                                                      "css", "scss", "map", "log", "resolved", "entitlements"]

    /// Whether to hide a result. A file typed by its full name with extension, such as "Package.swift", is still shown.
    public static func hides(path: String, name: String, query: String, isSystemSetting: Bool,
                             home: String = URL.homeDirectory.path) -> Bool {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.contains("."), name.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return false
        }
        if !isSystemSetting, path.hasPrefix("/System/Library/") || path.hasPrefix("/usr/") || path.hasPrefix("/Library/Apple/")
            || path.hasPrefix("/Library/Developer/") || path.hasPrefix("/opt/") {
            return true
        }
        if hiddenHomeFolders.contains(where: { path.hasPrefix(home + "/" + $0) }) {
            // The Codex outputs folder holds the installed apps; only its work folders are clutter.
            if path.hasPrefix(home + "/Documents/Codex/"), !path.contains("/git/work/") { return false }
            return true
        }
        if path.split(separator: "/").contains(where: { buildFolders.contains(String($0)) }) { return true }
        return codeExtensions.contains((name as NSString).pathExtension.lowercased())
    }
}

/// Extra score for teaching material and the lesson under way.
public enum SearchPriority {
    /// Folder names that mark teaching material.
    public static let teachingWords = ["academics", "teaching", "lesson", "student", "tuition", "worksheet",
                                       "exam", "paper", "notes", "class", "h2", "o level",
                                       "a level", "econ", "math"]

    /// +0.6 for files in a teaching folder or a student folder, +0.3 for documents of the kinds lessons use,
    /// and +1.5 for anything in the current lesson's student folder, which also includes the folder itself.
    public static func boost(path: String, category: SpotlightCategory, studentRoots: [String],
                             lessonFolder: String?) -> Double {
        var boost = 0.0
        let folders = (path as NSString).deletingLastPathComponent.lowercased()
        if studentRoots.contains(where: { path.hasPrefix($0) })
            || teachingWords.contains(where: { folders.contains($0) }) {
            boost += 0.6
        }
        if [.pdfs, .documents, .presentations, .spreadsheets].contains(category) { boost += 0.3 }
        if let lessonFolder, path == lessonFolder || path.hasPrefix(lessonFolder.hasSuffix("/") ? lessonFolder : lessonFolder + "/") {
            boost += 1.5
        }
        return boost
    }

    /// The student folder for the lesson under way, or starting within `lead`, by matching its title.
    public static func lessonFolderName(events: [AgendaEvent], now: Date, folderNames: [String],
                                        lead: TimeInterval = 30 * 60) -> String? {
        events.filter { !$0.allDay && $0.end > now && $0.start.timeIntervalSince(now) <= lead }
            .sorted { $0.start < $1.start }
            .lazy.compactMap { StudentFolders.match(eventTitle: $0.title, folderNames: folderNames) }
            .first
    }
}
