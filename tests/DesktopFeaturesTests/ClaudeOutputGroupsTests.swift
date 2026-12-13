import Foundation
import Testing
@testable import DesktopFeatures

private func output(_ folder: String, _ name: String, _ modified: Date = .distantPast) -> InboxFile {
    let directory = folder.replacingOccurrences(of: " / ", with: "/")
    return InboxFile(url: URL(fileURLWithPath: "/Fixtures/\(directory)/\(name)", isDirectory: false),
                     date: modified, source: .claudeOutputs, relativeFolder: folder)
}

@Test func claudeGroupsCombineSubjectAliasesAndPreferTheClosestDatedFolder() throws {
    let files = [
        output("01 O-Level English 1184 / 31 December 2026, Thursday", "Paper.pdf", .distantFuture),
        output("English 1184 / 2026-12-31 / Keys", "Paper.pdf"),
        output("English 1184 / 2026-12-01 / 1 January 2027, Friday / Keys", "Notes.pdf"),
        output("Additional Mathematics / 2026-12-13", "Answers.pdf"),
        output("02 O-Level Additional Mathematics 4049 / 2026-12-12", "Answers.pdf"),
        output("Robotics / 2027-01-02", "Plan.pdf")
    ]
    let subjects = ClaudeOutputGroups.build(files)
    #expect(subjects.map(\.title) == ["Robotics", "English 1184", "Additional Mathematics"])
    #expect(subjects.map(\.count) == [1, 3, 2])
    let english = try #require(subjects.first { $0.title == "English 1184" })
    #expect(english.days.map(\.title) == ["1 January 2027, Friday", "31 December 2026, Thursday"])
    let originals = subjects.flatMap(\.days).flatMap(\.files)
    #expect(originals.count == files.count)
    #expect(Set(originals) == Set(files))
}

@Test func claudeGroupsUseSingaporeMidnightAndPutUndatedFilesLast() throws {
    let midnight = Date(timeIntervalSince1970: 1_798_819_200) // 2 January 2027 at midnight in Singapore
    let files = [output("", "Unknown.pdf"), output("Claude outputs", "Early.pdf", midnight.addingTimeInterval(-1)),
                 output("", "Later.pdf", midnight), output("Claude outputs / 2027-01-02", "Key.pdf")]
    let subjects = ClaudeOutputGroups.build(files)
    #expect(subjects.map(\.title) == ["Other"])
    let days = try #require(subjects.first).days
    #expect(days.map(\.title) == ["2 January 2027, Saturday", "1 January 2027, Friday", "Undated"])
    #expect(days.first?.files.map(\.name) == ["Later.pdf", "Key.pdf"])
    #expect(days.last?.date == nil)
    #expect(ClaudeOutputGroups.build([]).isEmpty)
}

@Test func claudeGroupTiesUseNewestDayEditsThenNaturalSubjectAndFilePathOrder() {
    let edited = Date(timeIntervalSince1970: 1_798_761_600)
    let files = [output("Course 10 / 2027-01-01", "Notes.pdf", edited),
                 output("Course 2 / 2027-01-01", "Notes.pdf", edited),
                 output("Writing / 2027-01-01", "B.pdf", edited),
                 output("Writing / 2027-01-01", "C.pdf", edited.addingTimeInterval(5)),
                 output("Writing / 2027-01-01", "A.pdf", edited),
                 output("Course 10 / 2026-12-01", "Archive.pdf", edited.addingTimeInterval(60))]
    for input in [files, Array(files.reversed())] {
        let subjects = ClaudeOutputGroups.build(input)
        #expect(subjects.map(\.title) == ["Writing", "Course 2", "Course 10"])
        #expect(subjects.first?.days.first?.files.map(\.name) == ["C.pdf", "A.pdf", "B.pdf"])
    }
}

@Test func claudeDisclosureShowsOnlyFilesUnderOpenDatesAndKeepsTheTabTotal() throws {
    let files = [output("Physics / 2026-12-02", "Recent.pdf"), output("Physics / 2026-12-01", "Older.pdf"),
                 output("Music / 2026-12-01", "Score.pdf")]
    let groups = ClaudeOutputGroups.build(files)
    var state = InboxListing.Expansion()
    let initial = InboxListing(subjects: groups, search: "", expansion: state)
    #expect(initial.fileCount == files.count)
    #expect(initial.rows.count == 2)
    #expect(initial.rows.compactMap(\.file).isEmpty)
    let physics = try #require(initial.rows.first?.groupKey)
    state.toggle(physics)
    let open = InboxListing(subjects: groups, search: "", expansion: state)
    #expect(open.rows.count == 4)
    let latest = try #require(open.rows[1].groupKey)
    #expect(latest.day == "2 December 2026, Wednesday")
    state.toggle(latest)
    let visible = InboxListing(subjects: groups, search: "", expansion: state)
    #expect(visible.rows.compactMap(\.file) == [files[0]])
    state.toggle(physics)
    #expect(InboxListing(subjects: groups, search: "", expansion: state).rows == initial.rows)
    let all = InboxListing(subjects: groups, search: "", expansion: .init(expandAll: true))
    #expect(Set(all.rows.compactMap(\.file)) == Set(files))
    #expect(InboxListing(files: files).rows.compactMap(\.file) == files)
}

@Test func claudeSearchUsesMatchingDatesAndCountsAndReordersSubjects() {
    let files = [output("English 1184 / 2026-12-03", "Notes.pdf"), output("English 1184 / 2026-12-01", "Paper.pdf"),
                 output("Biology / 2026-12-02", "Paper.pdf")]
    let groups = ClaudeOutputGroups.build(files)
    let matches = InboxListing(subjects: groups, search: "paper December", expansion: .init(expandAll: true))
    #expect(matches.rows.compactMap(\.file) == [files[2], files[1]])
    #expect(matches.subjectCount == 2)
    #expect(matches.fileCount == 2)
    let single = InboxListing(subjects: groups, search: "english tuesday paper", expansion: .init(expandAll: true))
    #expect(single.rows.compactMap(\.file) == [files[1]])
    #expect(single.subjectCount == 1)
    #expect(InboxListing(subjects: groups, search: "xyz", expansion: .init()).rows.isEmpty)
}

private func contrast(_ foreground: ClaudeOutputTint.RGB, on background: ClaudeOutputTint.RGB) -> Double {
    func luminance(_ rgb: ClaudeOutputTint.RGB) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }
    let a = luminance(foreground)
    let b = luminance(background)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

private func readableGradient(_ tint: ClaudeOutputTint) -> Bool {
    for dark in [false, true] {
        let style = tint.rowStyle(dark: dark)
        guard style.start != style.end else { return false }
        for step in 0...10 {
            let paper = style.start.mixed(with: style.end, amount: Double(step) / 10)
            let badge = paper.mixed(with: .init(dark ? 0x000000 : 0xFFFFFF), amount: dark ? 0.18 : 0.65)
            guard contrast(style.label, on: paper) >= 4.5,
                  contrast(style.label, on: badge) >= 4.5 else { return false }
        }
    }
    return true
}

@Test func claudeSubjectColoursRemainDistinctAndReadable() {
    let titles = ["English 1184", "Elementary Mathematics", "Additional Mathematics", "General Paper",
                  "H1 Economics", "H2 Economics", "Biology", "Chemistry", "IB Language and Literature",
                  "IB MYP", "Social Studies", "O-Level Sciences", "Business and Admin", "A-Level Economics",
                  "Marked Scripts", "IB", "Other", "Unsorted", "Robotics"]
    let tints = titles.map(ClaudeOutputTint.subject)
    #expect(Set(tints.map(\.paper)).count == titles.count)
    #expect(tints.allSatisfy(readableGradient))
    #expect(ClaudeOutputTint.subject("H2 Economics").paper == .init(0xFFF0EE))
    #expect(ClaudeOutputTint.subject(" Robotics ") == .subject("robotics"))
}

@Test func claudeDayColoursUseSingaporeDaysAndSeparateWeeklyLessons() {
    let midnight = Date(timeIntervalSince1970: 1_798_819_200)
    let dates = (0..<366).map { midnight.addingTimeInterval(Double($0 * 86_400)) }
    let colours = dates.map(ClaudeOutputTint.day)
    #expect(colours.allSatisfy(readableGradient))
    #expect(ClaudeOutputTint.day(nil) != colours[0])
    #expect(ClaudeOutputTint.day(midnight.addingTimeInterval(86_399)) == colours[0])
    #expect(ClaudeOutputTint.day(midnight.addingTimeInterval(-1)) != colours[0])
    for interval in [1, 7] {
        #expect(zip(colours, colours.dropFirst(interval)).allSatisfy { $0.paper != $1.paper })
    }
}

@Test func claudeHeaderColoursSurviveSearchAndRegrouping() throws {
    let files = [output("English 1184 / 2026-12-14", "Quiz.pdf"),
                 output("01 O-Level English 1184 / 2026-12-13", "Paper.pdf"),
                 output("Biology / 13 December 2026, Sunday", "Paper.pdf")]
    func headers(_ search: String) -> [InboxListing.Header] {
        let list = InboxListing(subjects: ClaudeOutputGroups.build(files), search: search, expansion: .init(expandAll: true))
        return list.rows.compactMap {
            if case .header(let header) = $0 { return header }
            return nil
        }
    }
    let all = headers("")
    let results = headers("Paper")
    #expect(results.count == 4)
    for result in results {
        let original = try #require(all.first { $0.key == result.key })
        #expect(original.tint == result.tint)
    }
    let days = results.filter { $0.key.day != nil }
    #expect(Set(days.map(\.tint)).count == 1)
    #expect(Set(all.filter { $0.key.day != nil }.map(\.tint)).count == 2)
}
