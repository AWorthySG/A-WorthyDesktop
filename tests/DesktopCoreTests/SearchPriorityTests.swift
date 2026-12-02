import DesktopCore
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Test func openedResultsBecomeTheTopHitForThatSearch() throws {
    var learned = LearnedChoices()
    learned.record(query: "Econ ", resultID: "file:/a/H2 Economics", at: now)
    #expect(learned.boost(query: "econ", resultID: "file:/a/H2 Economics", now: now) >= 1.5)   // beats one band
    #expect(learned.boost(query: "ec", resultID: "file:/a/H2 Economics", now: now) > 1)         // while still typing
    #expect(learned.boost(query: "econ", resultID: "file:/a/Other", now: now) == 0)
    #expect(learned.boost(query: "math", resultID: "file:/a/H2 Economics", now: now) == 0)
    // Opening it again strengthens it; not opening it for months lets it fade.
    learned.record(query: "econ", resultID: "file:/a/H2 Economics", at: now)
    learned.record(query: "econ", resultID: "file:/a/H2 Economics", at: now)
    let strong = learned.boost(query: "econ", resultID: "file:/a/H2 Economics", now: now)
    #expect(strong > 2 && strong <= 3)
    #expect(learned.boost(query: "econ", resultID: "file:/a/H2 Economics", now: now + 90 * 86_400) < strong / 4)
    // It survives saving.
    let decoded = try JSONDecoder().decode(LearnedChoices.self, from: JSONEncoder().encode(learned))
    #expect(decoded == learned)
}

@Test func learnedChoicesStayBounded() {
    var learned = LearnedChoices()
    for index in 0..<(LearnedChoices.maximumSearches + 20) {
        learned.record(query: "search \(index)", resultID: "x", at: now + Double(index))
    }
    #expect(learned.choices.count == LearnedChoices.maximumSearches)
    #expect(learned.choices["search 0"] == nil)   // the stalest go first
    for index in 0..<12 { learned.record(query: "econ", resultID: "r\(index)", at: now + 1_000 + Double(index)) }
    #expect(learned.choices["econ"]?.count == LearnedChoices.maximumResultsPerSearch)
}

@Test func developerAndSystemClutterIsHidden() {
    let home = "/Users/teacher"
    func hides(_ path: String, query: String = "notes", setting: Bool = false) -> Bool {
        SearchNoise.hides(path: path, name: (path as NSString).lastPathComponent, query: query,
                          isSystemSetting: setting, home: home)
    }
    #expect(hides("/Users/teacher/Developer/App/Sources/Notes.swift"))
    #expect(hides("/Users/teacher/Documents/Codex/2026/git/work/build/A-Worthy Desktop.app"))
    #expect(!hides("/Users/teacher/Documents/Codex/2026/git/outputs/A-Worthy Desktop.app"))
    #expect(hides("/Users/teacher/Projects/site/node_modules/notes/index.html"))
    #expect(hides("/Users/teacher/Documents/notes-config.json"))
    #expect(hides("/System/Library/CoreServices/LinkedNotesUIService.app"))
    #expect(hides("/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/tidy"))
    #expect(hides("/Users/teacher/Library/Mobile Documents/com~apple~CloudDocs/Dev/site/src/pages/notes"))
    #expect(!hides("/System/Library/ExtensionKit/Extensions/Notes.appex", setting: true))
    #expect(!hides("/Users/teacher/Documents/Notes on Elasticity.pdf"))
    #expect(!hides("/System/Applications/Notes.app"))
    // Typing a file's exact name always finds it.
    #expect(!hides("/Users/teacher/Developer/App/Package.swift", query: "Package.swift"))
}

@Test func teachingMaterialAndTheCurrentLessonRankHigher() {
    let roots = ["/Users/teacher/Students"]
    let worksheet = SearchPriority.boost(path: "/Users/teacher/Academics/H2 Economics/Market failure.pdf",
                                         category: .pdfs, studentRoots: roots, lessonFolder: nil)
    let photo = SearchPriority.boost(path: "/Users/teacher/Pictures/Holiday.png", category: .images,
                                     studentRoots: roots, lessonFolder: nil)
    #expect(worksheet > photo && photo == 0)
    // "A-Worthy" is on nearly everything, so it does not mark teaching material by itself.
    #expect(SearchPriority.boost(path: "/Users/teacher/aworthy-website/pages/x.png", category: .images,
                                 studentRoots: roots, lessonFolder: nil) == 0)
    let studentFile = SearchPriority.boost(path: "/Users/teacher/Students/Ava/Essay.docx", category: .documents,
                                           studentRoots: roots, lessonFolder: "/Users/teacher/Students/Ava")
    #expect(studentFile >= 2.4)
    // A folder that only starts with the lesson's folder name is not inside it.
    let other = SearchPriority.boost(path: "/Users/teacher/Students/Avalon/Essay.docx", category: .documents,
                                     studentRoots: roots, lessonFolder: "/Users/teacher/Students/Ava")
    #expect(other < 1)
}

@Test func lessonFolderComesFromTheLessonUnderWayOrAboutToStart() {
    let folders = ["Ava", "Mia Lee", "Noah"]
    let events = [
        AgendaEvent(title: "Staff day", start: now - 3_600, end: now + 86_400, allDay: true),
        AgendaEvent(title: "Econs with Mia Lee", start: now + 20 * 60, end: now + 80 * 60),
        AgendaEvent(title: "Noah A Math", start: now + 3 * 3_600, end: now + 4 * 3_600),
    ]
    #expect(SearchPriority.lessonFolderName(events: events, now: now, folderNames: folders) == "Mia Lee")
    #expect(SearchPriority.lessonFolderName(events: events, now: now - 3_600, folderNames: folders) == nil)
    #expect(SearchPriority.lessonFolderName(events: events, now: now + 3 * 3_600, folderNames: folders) == "Noah")
}

@Test func everyWordOfASearchCanMatchAFileName() {
    let paper = SpotlightRanking.score(name: "AWorthy_H2_Econ_9570_P1_2026_Prelim.pdf", query: "9570 P1 2026",
                                       lastUsed: nil, isApplication: false, now: now)
    let unrelated = SpotlightRanking.score(name: "Timetable 2026.pdf", query: "9570 P1 2026",
                                           lastUsed: nil, isApplication: false, now: now)
    #expect(paper >= 2.5 && unrelated < 2)
}
