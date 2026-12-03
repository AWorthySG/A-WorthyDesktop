import DesktopCore
import Foundation
import Testing

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func time(_ hour: Int, _ minute: Int = 0, day: Int = 1) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Test func hotkeysAvoidReservedCombinationsAndHaveDistinctModifiers() {
    let commandOnly: UInt32 = 0x0100, controlOnly: UInt32 = 0x1000, commandOption: UInt32 = 0x0100 | 0x0800
    let masks = LauncherHotkey.allCases.map(\.carbonModifiers)
    #expect(Set(masks).count == LauncherHotkey.allCases.count)
    #expect(!masks.contains(commandOnly) && !masks.contains(controlOnly) && !masks.contains(commandOption))
    #expect(LauncherHotkey.allCases.allSatisfy { $0.keyCode == 49 })
    #expect(LauncherHotkey(rawValue: "optionSpace")?.label == "⌥ Space")
}

@Test func websiteShortcutsNormaliseAndRejectUnsafeAddresses() throws {
    let drive = try LauncherShortcut.website(name: nil, address: "  drive.google.com/drive/my-drive ")
    #expect(drive.location == "https://drive.google.com/drive/my-drive")
    #expect(drive.name == "drive.google.com")
    #expect(drive.kind == .website)

    let named = try LauncherShortcut.website(name: " LMS ", address: "http://lms.example.org")
    #expect(named.name == "LMS")
    #expect(named.location == "http://lms.example.org")

    for bad in ["", "javascript:alert(1)", "file:///etc/passwd", "ftp://example.com", "not a url", "https://", "nodot"] {
        #expect(throws: ShortcutError.invalidAddress) { try LauncherShortcut.website(name: "x", address: bad) }
    }
    #expect(throws: ShortcutError.invalidName) {
        try LauncherShortcut(name: "   ", kind: .folder, location: "/tmp")
    }
    #expect(throws: ShortcutError.invalidName) {
        try LauncherShortcut(name: String(repeating: "a", count: 61), kind: .folder, location: "/tmp")
    }
}

@Test func shortcutSearchMatchesNameOrLocationIgnoringCaseAndAccents() throws {
    let folder = try LauncherShortcut(name: "To mark", kind: .folder, location: "/Users/t/Économie Scripts")
    #expect(folder.matches("MARK"))
    #expect(folder.matches("economie"))
    #expect(folder.matches(""))
    #expect(!folder.matches("Users"))
    let site = try LauncherShortcut.website(name: "LMS", address: "lms.example.org")
    #expect(site.matches("example"))
}

@Test func workModesResolveOnlyItemsThatStillExist() {
    let a = UUID(), b = UUID(), gone = UUID(), s1 = UUID(), s2 = UUID()
    let mode = WorkMode(name: "Marking", symbol: "checkmark.seal", favoriteApplications: [a, gone], shortcuts: [s2, gone])
    let result = mode.resolve(applications: [a, b], shortcuts: [s1, s2])
    #expect(result.favorites == [a])
    #expect(result.visibleShortcuts == [s2])

    let showAll = WorkMode(name: "Personal", symbol: "house", shortcuts: [gone])
    #expect(showAll.resolve(applications: [a], shortcuts: [s1, s2]).visibleShortcuts == [s1, s2])

    let captured = mode.capturing(favorites: [b], shortcuts: [s1])
    #expect(captured.id == mode.id && captured.favoriteApplications == [b] && captured.shortcuts == [s1])
}

@Test func defaultModesAreStableAndDistinct() throws {
    let names = WorkMode.defaults.map(\.name)
    #expect(names == ["Teaching", "Marking", "Personal"])
    #expect(Set(WorkMode.defaults.map(\.id)).count == 3)
    let encoded = try JSONEncoder().encode(WorkMode.defaults)
    #expect(try JSONDecoder().decode([WorkMode].self, from: encoded) == WorkMode.defaults)
}

@Test func nextEventPrefersTheCurrentLessonThenTheNextOneToday() {
    let snapshot = AgendaSnapshot(events: [
        AgendaEvent(title: "Staff day", start: time(0), end: time(0, day: 2), allDay: true),
        AgendaEvent(title: "Econs 3A", start: time(9), end: time(10)),
        AgendaEvent(title: "Maths 4B", start: time(11), end: time(12)),
        AgendaEvent(title: "Tomorrow", start: time(8, day: 2), end: time(9, day: 2)),
    ])
    #expect(snapshot.nextEvent(at: time(9, 30), calendar: utc)?.title == "Econs 3A")
    #expect(snapshot.nextEvent(at: time(10, 15), calendar: utc)?.title == "Maths 4B")
    #expect(snapshot.nextEvent(at: time(13), calendar: utc) == nil)
    #expect(AgendaSnapshot().nextEvent(at: time(9), calendar: utc) == nil)
}

@Test func countdownLabelsRoundUpToTheMinute() {
    let event = AgendaEvent(title: "Lesson", start: time(10), end: time(11))
    #expect(AgendaSnapshot.countdown(to: event, at: time(10, 5)) == "Now")
    #expect(AgendaSnapshot.countdown(to: event, at: time(10)) == "Now")
    #expect(AgendaSnapshot.countdown(to: event, at: time(9, 35)) == "in 25 min")
    #expect(AgendaSnapshot.countdown(to: event, at: time(9, 59).addingTimeInterval(30)) == "in 1 min")
    #expect(AgendaSnapshot.countdown(to: event, at: time(9)) == "in 1 h")
    #expect(AgendaSnapshot.countdown(to: event, at: time(8, 55)) == "in 1 h 5 min")
}

@Test func todayTasksListOverdueAndDueTodayBeforeUndated() {
    let snapshot = AgendaSnapshot(tasks: [
        AgendaTask(title: "Next week", due: time(9, day: 8)),
        AgendaTask(title: "Upload marks", due: time(17)),
        AgendaTask(title: "Overdue report", due: time(9, day: 0 + 1).addingTimeInterval(-86_400)),
        AgendaTask(title: "Buy markers", due: nil),
        AgendaTask(title: "Call parent", due: time(8)),
    ])
    let titles = snapshot.todayTasks(at: time(12), calendar: utc).map(\.title)
    #expect(titles == ["Overdue report", "Call parent", "Upload marks", "Buy markers"])
    #expect(snapshot.todayTasks(at: time(12), limit: 2, calendar: utc).count == 2)
    #expect(snapshot.todayTasks(at: time(12), limit: 0, calendar: utc).isEmpty)
}

@Test func agendaTasksSavedWithoutTheAllDayFieldStillDecode() throws {
    let old = Data(#"{"events":[],"tasks":[{"title":"Mark 4B"}],"generated":0}"#.utf8)
    let snapshot = try JSONDecoder().decode(AgendaSnapshot.self, from: old)
    #expect(snapshot.tasks == [AgendaTask(title: "Mark 4B", due: nil)])
    #expect(snapshot.tasks.first?.allDay == nil)
}

@Test func quickAppShortcutsUseTheNumberKeysInOrder() {
    #expect(QuickAppShortcut.keyCode(at: 0) == 18)
    #expect(QuickAppShortcut.keyCode(at: 4) == 23)
    #expect(QuickAppShortcut.keyCode(at: 5) == 22)
    #expect(QuickAppShortcut.keyCode(at: 8) == 25)
    #expect(QuickAppShortcut.label(at: 0) == "⌃⌥1")
    #expect(QuickAppShortcut.label(at: 5) == "⌃⌥6")
}

@Test func quickAppShortcutsStopAfterNine() {
    #expect(QuickAppShortcut.keyCode(at: 9) == nil)
    #expect(QuickAppShortcut.label(at: 9) == nil)
    #expect(QuickAppShortcut.keyCode(at: -1) == nil)
}
