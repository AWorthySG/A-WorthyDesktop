import Foundation

/// The file rows keep their original URLs. The subject and day rows are view
/// state only, so changing the hierarchy never changes any iCloud directories.
struct InboxListing {
    struct Key: Hashable {
        let subject: String
        var day: String?
        var versionFolder: String?
    }

    struct Expansion {
        var expandAll = false
        private var overrides: Set<Key> = []

        init(expandAll: Bool = false) { self.expandAll = expandAll }

        func contains(_ key: Key) -> Bool { expandAll != overrides.contains(key) }

        mutating func toggle(_ key: Key) {
            if !overrides.insert(key).inserted { overrides.remove(key) }
        }
    }

    struct Header: Equatable {
        let key: Key
        let expanded: Bool
        let count: Int
        var latest: String?
        var date: Date?

        var tint: ClaudeOutputTint {
            key.day == nil ? .subject(key.subject) : .day(date)
        }
    }

    enum Row: Equatable {
        case header(Header)
        case file(InboxFile)

        var groupKey: Key? {
            if case .header(let header) = self { return header.key }
            return nil
        }

        var file: InboxFile? {
            if case .file(let file) = self { return file }
            return nil
        }
    }

    let rows: [Row]
    let fileCount: Int
    let subjectCount: Int
    let hasOpenSubject: Bool

    init(files: [InboxFile]) {
        rows = files.map(Row.file)
        fileCount = files.count
        subjectCount = 0
        hasOpenSubject = false
    }

    init(subjects: [ClaudeOutputGroups.Subject], search: String, expansion: Expansion) {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = terms.isEmpty ? subjects : subjects.compactMap { subject -> ClaudeOutputGroups.Subject? in
            let days = subject.days.compactMap { day -> ClaudeOutputGroups.Day? in
                let remaining = terms.filter {
                    !subject.title.localizedStandardContains($0) && !day.title.localizedStandardContains($0)
                }
                let files = remaining.isEmpty ? day.files : day.files.filter { file in
                    remaining.allSatisfy {
                        file.name.localizedStandardContains($0) || file.relativeFolder.localizedStandardContains($0)
                    }
                }
                return files.isEmpty ? nil : .init(date: day.date, title: day.title, files: files)
            }
            return days.isEmpty ? nil : .init(title: subject.title, days: days)
        }.sorted(by: ClaudeOutputGroups.newestFirst)

        var visible: [Row] = []
        var opened = false
        var count = 0
        for subject in matches {
            let key = Key(subject: subject.title)
            let expanded = expansion.contains(key)
            count += subject.count
            visible.append(.header(Header(key: key, expanded: expanded, count: subject.count,
                                          latest: subject.days.first?.title)))
            guard expanded else { continue }
            opened = true
            for day in subject.days {
                let dayKey = Key(subject: subject.title, day: day.title)
                let showFiles = expansion.contains(dayKey)
                visible.append(.header(Header(key: dayKey, expanded: showFiles, count: day.files.count, date: day.date)))
                if showFiles { visible.append(contentsOf: day.files.map(Row.file)) }
            }
        }
        rows = visible
        fileCount = count
        subjectCount = matches.count
        hasOpenSubject = opened
    }
}

extension InboxListing {
    /// Keep all peers visible when one name in the group matches the query.
    init(duplicates: [[InboxFile]], search: String) {
        var items: [InboxFile] = []
        for (index, group) in duplicates.enumerated() where group.contains(where: { $0.matches(.all, search: search) }) {
            for var file in group {
                file.relativeFolder = "Match \(index + 1) · \(group.count) copies"
                items.append(file)
            }
        }
        self.init(files: items)
    }
}

extension InboxListing {
    // Keep subject, folder and extension separate. Bare numbers ("Paper 2", "2026")
    // are meaningful in class material. Only remove an explicit revision suffix.
    private static let revision = try! NSRegularExpression(
        pattern: #"(?i)(?:[ _.\-]+(?:(?:v(?:er(?:sion)?)?|rev(?:ision)?)[ _.\-]*\d+(?:\.\d+)*|(?:draft|final|copy|edited|updated)(?:[ _.\-]*\d+)?)|[ _.\-]*\((?:(?:v|rev|version)\s*)?\d+\))+$"#)
    private static let dateFolder = try! NSRegularExpression(
        pattern: #"(?i)^(?:\d{4}-\d{2}-\d{2}|\d{1,2} [a-z]+ \d{4}(?:, [a-z]+)?)$"#)

    private static func family(_ file: InboxFile) -> Key? {
        let ext = file.url.pathExtension.lowercased()
        guard !file.url.hasDirectoryPath, InboxFile.documentTypes.contains(ext) else { return nil }
        let stem = file.url.deletingPathExtension().lastPathComponent
        let base = revision.stringByReplacingMatches(in: stem, range: NSRange(stem.startIndex..., in: stem),
                                                      withTemplate: "").trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty else { return nil }
        var folder = file.url.deletingLastPathComponent()
        let last = folder.lastPathComponent
        if file.source == .claudeOutputs, dateFolder.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)) != nil {
            folder.deleteLastPathComponent()
        }
        return Key(subject: base + "." + ext, versionFolder: folder.path)
    }

    /// A separate, optional view. Leave the newest document selectable even when
    /// older revisions are collapsed. A query matching one revision keeps its peers.
    init(versions files: [InboxFile], filter: InboxFile.Filter, search: String, expansion: Expansion) {
        let ordered = files.filter { $0.matches(filter, search: "") }.sorted {
            $0.date == $1.date ? $0.name.localizedStandardCompare($1.name) == .orderedDescending : $0.date > $1.date
        }
        let keyed = ordered.map { ($0, Self.family($0)) }
        var groups = [Key: [InboxFile]]()
        for (file, key) in keyed {
            if let key { groups[key, default: []].append(file) }
        }
        var visible = [Row]()
        var count = 0, families = 0
        for (file, key) in keyed {
            if let key {
                guard let group = groups.removeValue(forKey: key),
                      group.contains(where: { $0.matches(filter, search: search) }) else { continue }
                count += group.count
                if group.count > 1 {
                    families += 1
                    let expanded = expansion.contains(key)
                    visible.append(.header(Header(key: key, expanded: expanded, count: group.count,
                                                  latest: expanded ? "Newest first" : "Latest shown · Click for earlier versions")))
                    visible += (expanded ? group : [file]).map(Row.file)
                } else { visible.append(.file(file)) }
            } else if file.matches(filter, search: search) {
                visible.append(.file(file))
                count += 1
            }
        }
        rows = visible
        fileCount = count
        subjectCount = families
        hasOpenSubject = false
    }
}
