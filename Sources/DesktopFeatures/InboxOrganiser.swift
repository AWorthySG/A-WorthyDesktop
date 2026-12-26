import Darwin
import Foundation

enum InboxCommand: Equatable, Sendable {
    case duplicates, shelf, favourites
    case outputs(daysAgo: Int, claudeOnly: Bool, search: String)
    case recent(daysAgo: Int, search: String)

    var terms: String {
        switch self {
        case let .outputs(_, _, value), let .recent(_, value): value
        default: ""
        }
    }

    var title: String {
        switch self {
        case .shelf: "Shelf"
        case .favourites: "Favourites"
        case .duplicates: "Duplicate downloads"
        case let .outputs(days, claude, _): (days == 0 ? "Today" : "Yesterday") + (claude ? " · Claude" : " · Outputs")
        case let .recent(days, _): days == 0 ? "Today" : "Yesterday"
        }
    }

    /// Only known output locations and labelled downloads. Never open chat databases.
    func recent(_ files: [InboxFile], search: String, now: Date = Date()) -> [InboxFile] {
        let offset: Int
        switch self {
        case let .recent(days, _), let .outputs(days, _, _): offset = days
        default: return []
        }
        let cal = ClaudeOutputGroups.calendar
        guard let desired = cal.date(byAdding: .day, value: -offset, to: now) else { return [] }
        let terms = search.split(whereSeparator: \.isWhitespace)
        return files.filter { file in
            guard cal.isDate(file.date, inSameDayAs: desired) else { return false }
            let path = file.url.path
            if case .outputs(_, let onlyClaude, _) = self {
                let isClaude = file.source == .claudeOutputs || file.name.localizedStandardContains("Claude")
                let isChatGPT = file.relativeFolder == "ChatGPT" || path.localizedStandardContains("chatgpt")
                    || path.localizedStandardContains("chat gpt")
                guard isClaude || (!onlyClaude && isChatGPT) else { return false }
            }
            return terms.allSatisfy { part in
                let keyword = part.lowercased()
                if keyword == "chatgpt" {
                    return file.relativeFolder == "ChatGPT" || path.localizedStandardContains("chatgpt")
                        || path.localizedStandardContains("chat gpt")
                }
                if keyword == "worksheets" || keyword == "worksheet" {
                    let words = file.name.lowercased().split(whereSeparator: { !$0.isLetter })
                    return path.localizedStandardContains("worksheet") || words.contains("ws")
                }
                if keyword == "economics" {
                    return path.localizedStandardContains("econ")
                }
                return path.localizedStandardContains(String(part))
            }
        }
    }
}

struct InboxCollection: Sendable {
    private(set) var files: [InboxFile] = []

    func contains(_ file: InboxFile) -> Bool {
        files.contains { $0.url.standardizedFileURL.path == file.url.standardizedFileURL.path }
    }
    mutating func add(_ items: [InboxFile]) {
        var known = Set(files.map { $0.url.standardizedFileURL.path })
        files += items.filter { known.insert($0.url.standardizedFileURL.path).inserted }
    }
    mutating func remove(_ items: [InboxFile]) {
        let paths = Set(items.map { $0.url.standardizedFileURL.path })
        files.removeAll { paths.contains($0.url.standardizedFileURL.path) }
    }
    mutating func replace(_ old: URL, with new: URL?) {
        guard let index = files.firstIndex(where: { $0.url.path == old.path }) else { return }
        let file = files.remove(at: index)
        guard let new, !files.contains(where: { $0.url.path == new.path }) else { return }
        files.insert(InboxFile(url: new, date: file.date, source: file.source, relativeFolder: file.relativeFolder,
                               cloudOnly: file.cloudOnly), at: index)
    }
}

/// Suggestions only rank existing destinations. Their names are never interpreted as paths.
enum InboxFiling {
    private static func words(_ name: String) -> Set<String> {
        let ignore = ["the","and","for","files","outputs","worthy","paper","materials","class","folder","level"]
        let aliases = ["econ":"economics","econs":"economics","math":"mathematics","maths":"mathematics",
                       "chem":"chemistry","bio":"biology","phy":"physics","amath":"additional","amaths":"additional",
                       "emath":"elementary","emaths":"elementary","eng":"english"]
        let tokens = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(tokens.filter { $0.count > 1 && !ignore.contains($0) && ($0.count == 4 || Int($0) == nil) }
            .map { aliases[$0] ?? $0 })
    }

    static func suggestion(for file: InboxFile, destinations: [URL]) -> URL? {
        let source = file.url.deletingLastPathComponent().standardizedFileURL.path
        let terms = words(file.url.deletingPathExtension().lastPathComponent + " " + file.relativeFolder)
        var bestScore = 0
        var best: URL?
        var seen = Set<String>()
        for folder in destinations {
            let path = folder.standardizedFileURL.path
            guard path != source, seen.insert(path).inserted else { continue }
            let candidates = words(folder.lastPathComponent)
            let score = candidates.intersection(terms).count
            // A tie is ambiguous. Do not arbitrarily pick a student or subject.
            if score > bestScore { bestScore = score; best = folder }
            else if score == bestScore { best = nil }
        }
        return best
    }

    static func subjectFolders(_ subjects: [ClaudeOutputGroups.Subject]) -> [URL] {
        subjects.compactMap { subject in
            guard let file = subject.days.first?.files.first,
                  let folder = file.relativeFolder.components(separatedBy: " / ").first,
                  !folder.isEmpty, !folder.contains("/"), folder != "..", folder != ".",
                  subject.title != "Other" else { return nil }
            return InboxFile.claudeOutputsFolder.appending(path: folder, directoryHint: .isDirectory)
        }
    }
}

/// On-demand byte comparison, bounded in CPU, I/O and memory. Skip provider placeholders,
/// symlinks, aliases, hard links to the same inode and anything that changes during a read.
struct InboxDuplicates: Sendable {
    var groups: [[InboxFile]] = []
    var examined = 0
    var skipped = 0

    private struct Entry {
        let file: InboxFile
        let info: stat

        var size: Int { Int(info.st_size) }

        func unchanged(_ current: stat) -> Bool {
            current.st_dev == info.st_dev && current.st_ino == info.st_ino && current.st_size == info.st_size
                && current.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec
                && current.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
                && (current.st_flags & UInt32(SF_DATALESS)) == 0
        }
        func bytes() -> Data? {
            let fd = Darwin.open(file.url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            defer { Darwin.close(fd) }
            var actual = stat()
            guard fstat(fd, &actual) == 0, unchanged(actual) else { return nil }
            var bytes = Data(count: size)
            let done = bytes.withUnsafeMutableBytes { buffer in
                var read = 0
                while read < size {
                    guard !Task.isCancelled, let start = buffer.baseAddress else { return false }
                    let count = Darwin.read(fd, start.advanced(by: read), min(262_144, size - read))
                    guard count > 0 else { return false }
                    read += count
                }
                return true
            }
            guard done, fstat(fd, &actual) == 0, unchanged(actual),
                  lstat(file.url.path, &actual) == 0, unchanged(actual) else { return nil }
            return bytes
        }
    }

    static func find(in files: [InboxFile], budget: Int = 128 * 1_048_576) -> InboxDuplicates {
        var result = Self()
        var buckets: [Int: [Entry]] = [:]
        var visited = Set<String>()
        for file in files.prefix(200) {
            if Task.isCancelled { return Self() }
            var info = stat()
            let url = URL(fileURLWithPath: file.url.path, isDirectory: false)
            guard [.downloads, .telegram].contains(file.source), file.url.isFileURL, !file.cloudOnly,
                  lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0,
                  info.st_size >= 0, info.st_size <= 32 * 1_048_576,
                  visited.insert("\(info.st_dev)-\(info.st_ino)").inserted,
                  let meta = try? url.resourceValues(forKeys: [.volumeIsLocalKey,.isAliasFileKey,.ubiquitousItemDownloadingStatusKey]),
                  meta.volumeIsLocal == true, meta.isAliasFile != true,
                  meta.ubiquitousItemDownloadingStatus != .notDownloaded else { result.skipped += 1; continue }
            buckets[Int(info.st_size), default: []].append(Entry(file: file, info: info))
        }
        var remaining = budget
        result.skipped += max(0, files.count - 200)
        // Prefer small files, and keep at most one size bucket of bytes in memory.
        for size in buckets.keys.sorted() {
            guard let entries = buckets[size] else { continue }
            if entries.count == 1 { result.examined += 1; continue }
            var byContent: [Data: [InboxFile]] = [:]
            for entry in entries {
                guard !Task.isCancelled else { return Self() }
                guard remaining >= size else { result.skipped += 1; continue }
                remaining -= size
                guard let data = entry.bytes() else { result.skipped += 1; continue }
                result.examined += 1
                byContent[data, default: []].append(entry.file)
            }
            result.groups += byContent.values.filter { $0.count > 1 }
        }
        result.groups.sort { ($0.first?.url.path ?? "") < ($1.first?.url.path ?? "") }
        return result
    }
}
