import DesktopCore
import Foundation
import Testing

private func at(_ hour: Int, _ minute: Int = 0, day: Int = 1) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Test func lessonLinksAreFoundInAnyFieldAndOtherLinksAreIgnored() {
    #expect(LessonLink.find(in: [nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=x"])?.host == "us02web.zoom.us")
    #expect(LessonLink.find(in: ["https://school.edu.sg/timetable", "meet.google.com/abc-defg-hij"])?.host
            == "meet.google.com")
    #expect(LessonLink.find(in: ["https://www.thelessonspace.com/space/abc"]) != nil)
    #expect(LessonLink.find(in: ["https://teams.microsoft.com/l/meetup-join/x"]) != nil)
    #expect(LessonLink.find(in: ["https://school.edu.sg", "no link here", nil]) == nil)
    // A look-alike host is not a lesson link.
    #expect(LessonLink.find(in: ["https://zoom.us.example.com/j/1"]) == nil)
    #expect(LessonLink.find(in: ["ftp://zoom.us/file"]) == nil)
}

@Test func scheduledModeFollowsTheEventInProgress() {
    let events = [
        AgendaEvent(title: "Ava AMath", start: at(10), end: at(11)),
        AgendaEvent(title: "Marking: Sec 4 prelims", start: at(13), end: at(15)),
        AgendaEvent(title: "School holiday", start: at(0), end: at(23, 59), allDay: true),
    ]
    #expect(ScheduledMode.at(at(9), events: events) == .free)
    #expect(ScheduledMode.at(at(10, 30), events: events) == .teaching)
    #expect(ScheduledMode.at(at(11), events: events) == .free)   // the end time is exclusive
    #expect(ScheduledMode.at(at(14), events: events) == .marking)
    // Overlapping lesson and marking: marking wins.
    let overlap = events + [AgendaEvent(title: "Zoe English", start: at(14), end: at(15))]
    #expect(ScheduledMode.at(at(14, 30), events: overlap) == .marking)
    #expect(ScheduledMode.marking.modeName == "Marking" && ScheduledMode.free.modeName == "Personal")
}

@Test func nudgesFireOnceInTheFiveMinutesBeforeALesson() {
    let lesson = AgendaEvent(title: "Noah EMath", start: at(16), end: at(17))
    let allDay = AgendaEvent(title: "Exam week", start: at(0), end: at(23), allDay: true)
    #expect(LessonNudge.due([lesson, allDay], at: at(15, 54), alreadyNudged: []).isEmpty)
    #expect(LessonNudge.due([lesson, allDay], at: at(15, 55), alreadyNudged: []) == [lesson])
    #expect(LessonNudge.due([lesson], at: at(15, 58), alreadyNudged: [lesson.occurrenceKey]).isEmpty)
    #expect(LessonNudge.due([lesson], at: at(16), alreadyNudged: []).isEmpty)   // already started
}

@Test func quickRemindersReadTheTitleAndTime() {
    let now = at(10)
    let call = QuickReminder.parse("remind call the bookshop at 4pm", now: now)
    #expect(call?.title == "call the bookshop")
    #expect(call.flatMap(\.due).map { Calendar.current.component(.hour, from: $0) } == 16)
    #expect(call.flatMap(\.due).map { Calendar.current.isDate($0, inSameDayAs: now) } == true)

    let later = QuickReminder.parse("Remind me to send Ava's invoice tomorrow", now: now)
    #expect(later?.title == "send Ava's invoice")
    #expect(later.flatMap(\.due).map { Calendar.current.isDate($0, inSameDayAs: at(10, day: 2)) } == true)

    #expect(QuickReminder.parse("remind me to print worksheets", now: now) == QuickReminder(title: "print worksheets", due: nil))
    // A time already past today moves to tomorrow.
    let past = QuickReminder.parse("remind water plants 8am", now: now)
    #expect(past.flatMap(\.due).map { Calendar.current.isDate($0, inSameDayAs: at(8, day: 2)) } == true)

    #expect(QuickReminder.parse("Safari", now: now) == nil)
    #expect(QuickReminder.parse("remind ", now: now) == nil)
    #expect(QuickReminder.parse("remind 4pm", now: now) == nil)
}

@Test func studentFoldersMatchWholeNamesAndPreferTheLongest() {
    let folders = ["Ava", "Mia Lee", "Mia", "Leo ", "Le", "A", "Sam Ong"]
    #expect(StudentFolders.match(eventTitle: "Ava – AMath P1 review", folderNames: folders) == "Ava")
    #expect(StudentFolders.match(eventTitle: "Lesson with mia lee", folderNames: folders) == "Mia Lee")
    #expect(StudentFolders.match(eventTitle: "Leo: English", folderNames: folders) == "Leo ")
    #expect(StudentFolders.match(eventTitle: "Avalon open house", folderNames: folders) == nil)
    #expect(StudentFolders.match(eventTitle: "A lesson", folderNames: ["A"]) == nil)
    #expect(StudentFolders.search("mi", in: folders) == ["Mia", "Mia Lee"])
    #expect(StudentFolders.search("e", in: folders).isEmpty)
}

@Test func agendaEventsSavedWithoutJoinLinksStillDecode() throws {
    let old = #"{"title":"Ava","start":0,"end":3600,"allDay":false}"#
    let event = try JSONDecoder().decode(AgendaEvent.self, from: Data(old.utf8))
    #expect(event.joinURL == nil && event.title == "Ava")
}

@Test func joinIsOfferedFromFifteenMinutesBeforeALessonUntilItEnds() {
    let link = URL(string: "https://zoom.us/j/1")!
    let lesson = AgendaEvent(title: "Ava", start: at(16), end: at(17), joinURL: link)
    let offline = AgendaEvent(title: "Zoe at home", start: at(15, 50), end: at(16, 30))
    let agenda = AgendaSnapshot(events: [offline, lesson])
    #expect(agenda.joinableEvent(at: at(15, 44)) == nil)
    #expect(agenda.joinableEvent(at: at(15, 45)) == lesson)
    #expect(agenda.joinableEvent(at: at(16, 59)) == lesson)
    #expect(agenda.joinableEvent(at: at(17)) == nil)
}

@Test func lessonFolderLinksCarryTheTitleOnly() throws {
    let event = AgendaEvent(title: "Ava & Mia: AMath P1?", start: at(16), end: at(17))
    let link = try #require(LessonFolderLink.url(for: event))
    #expect(link.scheme == "aworthydesktop" && link.host == "lesson-folder")
    #expect(LessonFolderLink.eventTitle(in: link) == event.title)
    #expect(LessonFolderLink.eventTitle(in: URL(string: "aworthydesktop://themes")!) == nil)
    #expect(LessonFolderLink.eventTitle(in: URL(string: "https://lesson-folder.example/?title=x")!) == nil)
    #expect(LessonFolderLink.eventTitle(in: URL(string: "aworthydesktop://lesson-folder?title=")!) == nil)
}

@Test func widgetRedrawsAtLessonBoundariesAndEveryQuarterHour() {
    let now = at(15)
    let agenda = AgendaSnapshot(events: [
        AgendaEvent(title: "Ava", start: at(16, 10), end: at(17, 10)),
        AgendaEvent(title: "Holiday", start: at(0), end: at(23), allDay: true),
        AgendaEvent(title: "Late", start: at(23), end: at(23, 30)),
    ])
    let dates = agenda.widgetRefreshDates(from: now, hours: 6)
    #expect(dates.first == now && dates == dates.sorted())
    #expect(dates.contains(at(15, 55)) && dates.contains(at(16, 10)) && dates.contains(at(17, 10)))
    #expect(dates.contains(at(15, 15)) && !dates.contains(at(23)))
    #expect(Set(dates).count == dates.count)
}
