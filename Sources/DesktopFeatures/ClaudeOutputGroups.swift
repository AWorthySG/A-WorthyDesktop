import Foundation

/// Groups metadata for the Claude tab without changing the scan order used by All.
struct ClaudeOutputGroups: Sendable {
    struct Subject: Sendable {
        let title: String
        let days: [Day]
        var count: Int { days.reduce(0) { $0 + $1.files.count } }
    }

    struct Day: Sendable {
        let date: Date?
        let title: String
        let files: [InboxFile]
    }

    static func newestFirst(_ lhs: Subject, _ rhs: Subject) -> Bool {
        let leftDay = lhs.days.first?.date ?? .distantPast
        let rightDay = rhs.days.first?.date ?? .distantPast
        if leftDay != rightDay { return leftDay > rightDay }
        let leftEdit = lhs.days.first?.files.first?.date ?? .distantPast
        let rightEdit = rhs.days.first?.files.first?.date ?? .distantPast
        if leftEdit != rightEdit { return leftEdit > rightEdit }
        let order = lhs.title.compare(rhs.title, options: [.caseInsensitive, .numeric], locale: Locale(identifier: "en_SG"))
        return order == .orderedSame ? lhs.title < rhs.title : order == .orderedAscending
    }

    private static func subjectTitle(_ folder: String) -> String {
        let name = folder.replacingOccurrences(of: #"^[0-9]{2} +"#, with: "", options: .regularExpression)
        switch name.lowercased() {
        case "", "claude outputs": return "Other"
        case "o-level english 1184", "english 1184": return "English 1184"
        case "o-level additional mathematics 4049", "additional mathematics": return "Additional Mathematics"
        case "o-level elementary mathematics 4052", "elementary mathematics": return "Elementary Mathematics"
        case "o-level chemistry 6092", "chemistry": return "Chemistry"
        case "a-level economics (h1 and h2 9570)": return "A-Level Economics"
        case "ib (economics, mathematics, language and literature)": return "IB"
        case "marked scripts (by student)": return "Marked Scripts"
        default: return name
        }
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
    }()

    static func build(_ files: [InboxFile]) -> [Subject] {
        func formatter(_ format: String) -> DateFormatter {
            let value = DateFormatter()
            value.locale = Locale(identifier: "en_US_POSIX")
            value.calendar = calendar
            value.timeZone = calendar.timeZone
            value.dateFormat = format
            value.isLenient = false
            return value
        }
        let readable = formatter("d MMMM yyyy")
        let iso = formatter("yyyy-MM-dd")
        let heading = formatter("d MMMM yyyy, EEEE")

        func folderDay(_ component: String) -> Date? {
            guard component.first?.isNumber == true else { return nil }
            // Ignore the written weekday and derive it from the calendar date.
            let date = component.prefix { $0 != "," }.trimmingCharacters(in: .whitespaces)
            if date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                return iso.date(from: date)
            }
            guard date.range(of: #"^\d{1,2} [A-Za-z]+ \d{4}$"#, options: .regularExpression) != nil else { return nil }
            return readable.date(from: date)
        }

        typealias Folder = (subject: String, day: Date?)
        var folders: [String: Folder] = [:]
        var groups: [String: [Date?: [InboxFile]]] = [:]
        for file in files {
            let path = file.relativeFolder
            let folder: Folder
            if let known = folders[path] {
                folder = known
            } else {
                var title: String?
                var day: Date?
                for part in path.components(separatedBy: " / ") {
                    if let parsed = folderDay(part) { day = parsed }
                    else if title == nil && !part.isEmpty { title = subjectTitle(part) }
                }
                folder = (title ?? "Other", day)
                folders[path] = folder
            }
            let day = folder.day ?? (file.date == .distantPast ? nil : calendar.startOfDay(for: file.date))
            groups[folder.subject, default: [:]][day, default: []].append(file)
        }

        return groups.map { title, buckets in
            let days = buckets.map { date, items in
                let ordered = items.sorted { $0.date == $1.date ? $0.url.path < $1.url.path : $0.date > $1.date }
                return Day(date: date, title: date.map { heading.string(from: $0) } ?? "Undated", files: ordered)
            }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            return Subject(title: title, days: days)
        }.sorted(by: newestFirst)
    }
}
