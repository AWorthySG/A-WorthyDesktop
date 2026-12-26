import Foundation

/// The file rows keep their original URLs. The subject and day rows are view
/// state only, so changing the hierarchy never changes any iCloud directories.
struct InboxListing {
    struct Key: Hashable {
        let subject: String
        var day: String?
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
