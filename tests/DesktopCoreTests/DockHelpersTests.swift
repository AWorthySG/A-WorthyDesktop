import DesktopCore
import Foundation
import Testing

@Test func badgesShowCountsAndHideEmptyLabels() {
    #expect(DockBadge.text(nil) == nil)
    #expect(DockBadge.text("  ") == nil)
    #expect(DockBadge.text("0") == nil)
    #expect(DockBadge.text("7") == "7")
    #expect(DockBadge.text("100") == "99+")
    #expect(DockBadge.text("!") == "!")
    #expect(DockBadge.text("New message") == "New ")
}

@Test func recentFilesAreGroupedByAppNewestFirst() {
    let day: TimeInterval = 86_400
    let now = Date(timeIntervalSince1970: 1_000_000)
    func file(_ name: String, _ age: Double, _ app: String?) -> RecentDocuments.File {
        .init(url: URL(fileURLWithPath: "/Users/t/Documents/\(name)"), lastUsed: now - age * day, appBundleID: app)
    }
    let grouped = RecentDocuments.byApp([file("old.docx", 5, "word"), file("new.docx", 1, "word"),
                                         file("deck.pptx", 2, "ppt"), file("loose.bin", 0, nil),
                                         file("third.docx", 3, "word")], perApp: 2)
    #expect(grouped["word"]?.map(\.lastPathComponent) == ["new.docx", "third.docx"])
    #expect(grouped["ppt"]?.map(\.lastPathComponent) == ["deck.pptx"])
    #expect(grouped.count == 2)
}

@Test func recentFilesSkipLibraryHiddenFilesAndApps() {
    let home = URL(fileURLWithPath: "/Users/t")
    #expect(RecentDocuments.isWorthShowing(URL(fileURLWithPath: "/Users/t/Documents/Essay.docx"), home: home))
    #expect(!RecentDocuments.isWorthShowing(URL(fileURLWithPath: "/Users/t/Library/Caches/x.json"), home: home))
    #expect(!RecentDocuments.isWorthShowing(URL(fileURLWithPath: "/Users/t/.config/x.txt"), home: home))
    #expect(RecentDocuments.isWorthShowing(URL(fileURLWithPath: "/Users/t/Library/CloudStorage/Drive/Notes.pdf"), home: home))
    #expect(!RecentDocuments.isWorthShowing(URL(fileURLWithPath: "/Applications/Zoom.app"), home: home))
}

@Test func folderStackListsNewestVisibleItemsFirst() {
    func item(_ name: String, _ seconds: Double?, hidden: Bool = false) -> FolderStack.Item {
        .init(url: URL(fileURLWithPath: "/d/\(name)"), date: seconds.map { Date(timeIntervalSince1970: $0) }, isHidden: hidden)
    }
    let urls = FolderStack.newest([item("b.pdf", nil), item("old.pdf", 10), item(".DS_Store", 99),
                                   item("secret", 98, hidden: true), item("new.pdf", 50), item("a.pdf", nil)], limit: 4)
    #expect(urls.map(\.lastPathComponent) == ["new.pdf", "old.pdf", "a.pdf", "b.pdf"])
}

@Test func folderStackPopupSitsAbovePointerAndStaysOnScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let size = CGSize(width: 320, height: 400)
    #expect(FolderStack.popupOrigin(pointer: CGPoint(x: 700, y: 60), size: size, within: screen) == CGPoint(x: 540, y: 72))
    #expect(FolderStack.popupOrigin(pointer: CGPoint(x: 20, y: 60), size: size, within: screen).x == 8)
    #expect(FolderStack.popupOrigin(pointer: CGPoint(x: 1460, y: 60), size: size, within: screen).x == 1142)
    #expect(FolderStack.popupOrigin(pointer: CGPoint(x: 700, y: 900), size: size, within: screen).y == 548)
}

@Test func teachingModeHidesEverythingButLessonApps() {
    let running: [(bundleID: String, hidden: Bool)] = [
        ("com.apple.mail", false), ("us.zoom.xos", false), ("sg.aworthy.desktop", false),
        ("com.apple.Notes", true), ("net.whatsapp.WhatsApp", false), ("com.apple.mail", false),
        ("com.google.Chrome.app.glehcgipolpjgbnbphkpddlooebplenl", false),
    ]
    #expect(TeachingMode.appsToHide(running: running, own: "sg.aworthy.desktop")
            == ["com.apple.mail", "us.zoom.xos", "net.whatsapp.WhatsApp"])
    #expect(TeachingMode.keepsVisible("com.google.Chrome.app.bjegdhmhbocbmieaadifinpcfmapepil", own: "x"))
    #expect(!TeachingMode.keepsVisible("us.zoom.xos", own: "x"))
    #expect(!TeachingMode.keepsVisible(nil, own: "x"))
}

@Test func lessonTimerCountsUpOrDown() {
    #expect(LessonTimer.caption(elapsed: 0, length: nil) == ("0:00", .running))
    #expect(LessonTimer.caption(elapsed: 247, length: nil).text == "4:07")
    #expect(LessonTimer.caption(elapsed: 3900, length: nil).text == "1h05")
    #expect(LessonTimer.caption(elapsed: 60, length: 3600) == ("59:00", .running))
    #expect(LessonTimer.caption(elapsed: 3300, length: 3600) == ("5:00", .endingSoon))
    #expect(LessonTimer.caption(elapsed: 3599.4, length: 3600) == ("0:01", .endingSoon))
    #expect(LessonTimer.caption(elapsed: 3600, length: 3600) == ("+0:00", .over))
    #expect(LessonTimer.caption(elapsed: 3725, length: 3600) == ("+2:05", .over))
    #expect(LessonTimer.caption(elapsed: 5400, length: 7200).text == "30:00")
    #expect(LessonTimer.caption(elapsed: 0, length: 7200).text == "2h00")
}

@Test func folderDropsMoveCopyOrSkip() {
    let folder = URL(fileURLWithPath: "/Users/t/Documents/Notes")
    #expect(FolderDrop.action(for: URL(fileURLWithPath: "/Users/t/Desktop/a.pdf"), into: folder, sameVolume: true) == .move)
    #expect(FolderDrop.action(for: URL(fileURLWithPath: "/Volumes/USB/a.pdf"), into: folder, sameVolume: false) == .copy)
    #expect(FolderDrop.action(for: URL(fileURLWithPath: "/Users/t/Documents/Notes/a.pdf"), into: folder, sameVolume: true) == .skip)
    #expect(FolderDrop.action(for: folder, into: folder, sameVolume: true) == .skip)
    #expect(FolderDrop.action(for: URL(fileURLWithPath: "/Users/t/Documents"), into: folder, sameVolume: true) == .skip)
    #expect(FolderDrop.action(for: URL(fileURLWithPath: "/Users/t/Documents/Notes 2"), into: folder, sameVolume: true) == .move)
}

@Test func screenCapturesByFlagOrName() {
    #expect(ScreenCaptures.isCapture(name: "Screenshot 2026-12-03 at 10.00.png", flagged: false))
    #expect(ScreenCaptures.isCapture(name: "Bildschirmfoto.png", flagged: true))
    #expect(!ScreenCaptures.isCapture(name: "Worksheet.pdf", flagged: false))
    #expect(!ScreenCaptures.isCapture(name: ".Screenshot.png", flagged: true))
}

@Test func lessonChimeWaitsForTheEnd() {
    #expect(LessonTimer.chimeDelay(elapsed: 0, length: nil) == nil)
    #expect(LessonTimer.chimeDelay(elapsed: 600, length: 3600) == 3000)
    #expect(LessonTimer.chimeDelay(elapsed: 3600, length: 3600) == nil)
    #expect(LessonTimer.chimeDelay(elapsed: -5, length: 60) == 60)
}

@Test func lessonLogRowsAreSpreadsheetSafe() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
    let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 9, minute: 5))!
    let end = start.addingTimeInterval(89.6 * 60)
    #expect(LessonLog.row(start: start, end: end, student: "Student A", folder: "Econ, Paper 1", calendar: calendar)
            == "2026-12-03,09:05,10:34,90,Student A,\"Econ, Paper 1\"")
    #expect(LessonLog.row(start: start, end: start, student: nil, folder: nil, calendar: calendar)
            == "2026-12-03,09:05,09:05,0,,")
    #expect(LessonLog.field("Say \"hi\"") == "\"Say \"\"hi\"\"\"")
    #expect(LessonLog.field("plain") == "plain")
}

@Test func teachingPromptOffersTheLessonStartingNow() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func event(_ title: String, _ startMinutes: Double, _ length: Double = 60, allDay: Bool = false) -> AgendaEvent {
        AgendaEvent(title: title, start: now + startMinutes * 60, end: now + (startMinutes + length) * 60, allDay: allDay)
    }
    let lesson = event("Lesson A", -5)
    #expect(TeachingPrompt.offer(events: [lesson], now: now, dismissed: [])?.title == "Lesson A")
    #expect(TeachingPrompt.offer(events: [lesson], now: now, dismissed: [lesson.occurrenceKey]) == nil)
    #expect(TeachingPrompt.offer(events: [event("Lesson B", 1)], now: now, dismissed: [])?.title == "Lesson B")
    #expect(TeachingPrompt.offer(events: [event("Later", 10)], now: now, dismissed: []) == nil)
    #expect(TeachingPrompt.offer(events: [event("Long ago", -20)], now: now, dismissed: []) == nil)
    #expect(TeachingPrompt.offer(events: [event("Marking essays", 0)], now: now, dismissed: []) == nil)
    #expect(TeachingPrompt.offer(events: [event("Holiday", -1, allDay: true)], now: now, dismissed: []) == nil)
}

@Test func batteryNudgeOnlyBeforeLessonsWhenLow() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let soon = [AgendaEvent(title: "Lesson", start: now + 600, end: now + 4200)]
    #expect(BatteryNudge.warns(percent: 20, charging: false, events: soon, now: now))
    #expect(!BatteryNudge.warns(percent: 20, charging: true, events: soon, now: now))
    #expect(!BatteryNudge.warns(percent: 30, charging: false, events: soon, now: now))
    #expect(!BatteryNudge.warns(percent: nil, charging: false, events: soon, now: now))
    #expect(!BatteryNudge.warns(percent: 10, charging: false, events: [], now: now))
    #expect(!BatteryNudge.warns(percent: 10, charging: false,
                                events: [AgendaEvent(title: "Later", start: now + 7200, end: now + 9000)], now: now))
}

@Test func monthlyHoursFromTheLessonLog() {
    let csv = """
    Date,Start,End,Minutes,Student,Folder
    2026-12-01,09:00,10:00,60,Student A,Econ
    2026-12-02,09:00,10:30,90,"Student B, Group",Econ
    2026-12-03,09:00,09:30,30,Student A,
    2026-11-30,09:00,10:00,60,Student A,Econ
    2026-12-04,09:00,09:45,45,,
    """
    let summary = LessonLog.monthlyMinutes(csv: csv, month: "2026-12")
    #expect(summary.map(\.student) == ["Student A", "Student B, Group", "Other"])
    #expect(summary.map(\.minutes) == [90, 90, 45])
    #expect(LessonLog.duration(45) == "45m")
    #expect(LessonLog.duration(120) == "2h")
    #expect(LessonLog.duration(390) == "6h 30m")
    #expect(LessonLog.fields(#"a,"b ""c"", d",,e"#) == ["a", #"b "c", d"#, "", "e"])
}

@Test func topBarStepsAsideOnlyOverWindowsNearThePointer() {
    let bar = CGRect(x: 500, y: 900, width: 400, height: 40)
    #expect(TopBarReveal.stepsAside(pointer: CGPoint(x: 700, y: 920), bar: bar, windowBeneath: true))
    #expect(TopBarReveal.stepsAside(pointer: CGPoint(x: 700, y: 890), bar: bar, windowBeneath: true))
    #expect(!TopBarReveal.stepsAside(pointer: CGPoint(x: 700, y: 920), bar: bar, windowBeneath: false))
    #expect(!TopBarReveal.stepsAside(pointer: CGPoint(x: 700, y: 700), bar: bar, windowBeneath: true))
    #expect(TopBarReveal.screenRect(fromWindowServer: CGRect(x: 10, y: 30, width: 100, height: 50), mainDisplayHeight: 1000)
            == CGRect(x: 10, y: 920, width: 100, height: 50))
}

@Test func topBarSplitsBelowTheMenuBarStripOnlyWhenTheMenuBarHides() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let left = CGRect(x: 0, y: 924, width: 645.5, height: 32), right = CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
    #expect(TopBarLayout.placement(screen: screen, leftOfNotch: left, rightOfNotch: right, menuBarHides: true)
            == .split(strip: CGRect(x: 0, y: 856, width: 1470, height: 66), gap: 633.5...836.5))
    #expect(TopBarLayout.placement(screen: screen, leftOfNotch: left, rightOfNotch: right, menuBarHides: false) == .below)
    #expect(TopBarLayout.placement(screen: screen, leftOfNotch: nil, rightOfNotch: nil, menuBarHides: true) == .below)
    let second = CGRect(x: 1470, y: 0, width: 1470, height: 956)
    let secondLeft = CGRect(x: 1470, y: 924, width: 645.5, height: 32)
    let secondRight = CGRect(x: 2294.5, y: 924, width: 645.5, height: 32)
    #expect(TopBarLayout.placement(screen: second, leftOfNotch: secondLeft, rightOfNotch: secondRight, menuBarHides: true)
            == .split(strip: CGRect(x: 1470, y: 856, width: 1470, height: 66), gap: 633.5...836.5))
}

@Test func finderSafariAndChromeListTheirWindowsWhenClicked() {
    #expect(FinderStack.windowListingApps == ["com.apple.finder", "com.apple.Safari", "com.google.Chrome"])
    #expect(!FinderStack.windowListingApps.contains("com.apple.mail"))
}

@Test func finderStackListsTitledWindowsAndSidebarPlaces() {
    let windows = FinderStack.listedWindows(["Downloads", nil, "  ", "Documents"])
    #expect(windows.map(\.index) == [0, 3])
    #expect(windows.map(\.title) == ["Downloads", "Documents"])
    let home = URL(filePath: "/Users/test")
    #expect(FinderStack.places(home: home).map(\.path) ==
            ["/Users/test/Desktop", "/Users/test/Documents", "/Users/test/Downloads", "/Users/test", "/Applications"])
}

@Test func browserWindowsAreScriptedOnEveryDesktop() {
    #expect(BrowserWindows.tabsScript("com.apple.Safari")?.contains("miniaturized of w") == true)
    #expect(BrowserWindows.tabsScript("com.google.Chrome")?.contains("incognito") == true)
    #expect(BrowserWindows.tabsScript("com.apple.finder") == nil)
    #expect(BrowserWindows.raiseScript("com.google.Chrome", windowID: 42)?.contains("window id 42") == true)
    #expect(BrowserWindows.selectTabScript("com.apple.Safari", windowID: 4, tabIndex: 2)?.contains("set current tab of w to tab 2 of w") == true)
    #expect(BrowserWindows.closeTabScript("com.google.Chrome", windowID: 9, tabIndex: 3) == "tell application id \"com.google.Chrome\" to close tab 3 of window id 9")
    let output = "12\t1\t0\t0\thttps://a.test\tNews\n12\t2\t1\t0\thttps://b.test\tMail\twith tab\n"
        + "7\t1\t1\t1\thttps://secret.test\t \nbad line\n31\t1\t1\t0\tfavorites://\t\n"
    let windows = BrowserWindows.parseTabs(output)
    #expect(windows.map(\.id) == [12, 7, 31])
    #expect(windows[0].title == "Mail\twith tab")
    #expect(windows[0].tabs.map(\.index) == [1, 2])
    #expect(windows[1].title == "https://secret.test" && windows[1].isPrivate)
    #expect(BrowserWindows.session(windows) == [["https://a.test", "https://b.test"]])
}

@Test func browserSessionsReopenWithEscapedAddresses() {
    let script = BrowserWindows.reopenScript("com.google.Chrome", session: [["https://a.test/?q=\"x\"", "https://b.test"]])
    #expect(script?.contains("set URL of active tab of w to \"https://a.test/?q=\\\"x\\\"\"") == true)
    #expect(script?.contains("make new tab at end of tabs of w with properties {URL:\"https://b.test\"}") == true)
    #expect(BrowserWindows.reopenScript("com.apple.Safari", session: [["https://a.test"]])?.contains("make new document") == true)
    #expect(BrowserWindows.reopenScript("com.apple.Safari", session: []) == nil)
}

@Test func popupSearchMatchesEveryWordIgnoringCase() {
    #expect(PopupSearch.matches("", "Anything"))
    #expect(PopupSearch.matches("maths  WORK", "Year 9 Maths homework"))
    #expect(PopupSearch.matches("cafe", "Café notes"))
    #expect(!PopupSearch.matches("maths essay", "Year 9 Maths homework"))
}

@Test func webPinsAcceptTypedAddresses() {
    #expect(WebPin.address("canvas.school.edu/courses")?.absoluteString == "https://canvas.school.edu/courses")
    #expect(WebPin.address(" https://docs.google.com/d/1 ")?.host() == "docs.google.com")
    #expect(WebPin.address("http://localhost:3000")?.port == 3000)
    #expect(WebPin.address("not a url") == nil)
    #expect(WebPin.address("hello") == nil)
    #expect(WebPin.address("ftp://files.test") == nil)
    #expect(WebPin.caption(for: URL(string: "https://www.khanacademy.org")!) == "Khanacademy")
    #expect(WebPin.caption(for: URL(string: "https://docs.google.com/x")!) == "Docs")
    #expect(WebPin.iconAddresses(for: URL(string: "https://a.test:8443/p/q")!).first?.absoluteString
        == "https://a.test:8443/apple-touch-icon.png")
    #expect(BrowserWindows.currentPageScript("com.apple.Safari")?.contains("current tab of front window") == true)
}

@Test func webPinIconsAreFoundInPageHTML() {
    let page = URL(string: "https://lms.test/home/")!
    let html = #"<head><link rel="stylesheet" href="a.css"><link rel='icon' href='/i.png'><LINK REL="apple-touch-icon" HREF="touch.png"></head>"#
    #expect(WebPin.iconLink(inHTML: html, page: page)?.absoluteString == "https://lms.test/home/touch.png")
    #expect(WebPin.iconLink(inHTML: #"<link href="/f.ico" rel="shortcut icon">"#, page: page)?.absoluteString == "https://lms.test/f.ico")
    #expect(WebPin.iconLink(inHTML: "<p>none</p>", page: page) == nil)
}

@Test func downloadsBadgeCountsFinishedNewArrivals() {
    let seen = Date(timeIntervalSince1970: 100)
    func item(_ name: String, _ seconds: Double?, hidden: Bool = false) -> FolderStack.Item {
        .init(url: URL(fileURLWithPath: "/d/\(name)"), date: seconds.map { Date(timeIntervalSince1970: $0) }, isHidden: hidden)
    }
    let items = [item("old.pdf", 50), item("new.pdf", 150), item("half.pdf.crdownload", 160), item(".DS_Store", 170),
                 item("secret", 180, hidden: true), item("nodate", nil), item("also new.zip", 200)]
    #expect(DownloadsBadge.newCount(items, since: seen) == 2)
    #expect(DownloadsBadge.newCount(items, since: nil) == 0)
    #expect(DownloadsBadge.text(0) == nil && DownloadsBadge.text(7) == "7" && DownloadsBadge.text(140) == "99+")
}

@Test func filePreviewSkipsFoldersAppsAndUnfinishedDownloads() {
    let dir = URL(fileURLWithPath: "/tmp/x")
    #expect(FilePreviewRule.shouldPreview(dir.appendingPathComponent("notes.pdf"), isFolder: false))
    #expect(FilePreviewRule.shouldPreview(dir.appendingPathComponent("Photo.JPG"), isFolder: false))
    #expect(!FilePreviewRule.shouldPreview(dir.appendingPathComponent("Lessons"), isFolder: true))
    #expect(!FilePreviewRule.shouldPreview(dir.appendingPathComponent("Tool.app"), isFolder: false))
    #expect(!FilePreviewRule.shouldPreview(dir.appendingPathComponent("video.mp4.crdownload"), isFolder: false))
    #expect(!FilePreviewRule.shouldPreview(dir.appendingPathComponent(".DS_Store"), isFolder: false))
    #expect(!FilePreviewRule.shouldPreview(URL(string: "https://example.com/a.pdf")!, isFolder: false))
}

@Test func largeLauncherControlsKeepTheirSizeAcrossCameraHeights() {
    #expect(TopBarLayout.buttonSide >= 44)
    #expect(TopBarLayout.appButtonSide >= 52)
    #expect(TopBarLayout.appButtonSide > TopBarLayout.buttonSide)
    #expect(TopBarLayout.height - TopBarLayout.appButtonSide >= 14)
    let screen = CGRect(x: -1470, y: 0, width: 1470, height: 956)
    for height: CGFloat in [24, 32, 37] {
        let left = CGRect(x: screen.minX, y: screen.maxY - height, width: 645.5, height: height)
        let right = left.offsetBy(dx: 824.5, dy: 0)
        guard case let .split(strip, gap) = TopBarLayout.placement(
            screen: screen, leftOfNotch: left, rightOfNotch: right, menuBarHides: true
        ) else {
            Issue.record("Expected a split launcher")
            return
        }
        #expect(Double(strip.height) == TopBarLayout.height)
        let gapAbove = Double(left.minY - strip.maxY)
        #expect(gapAbove == TopBarLayout.menuBarGap)
        #expect(gap == 633.5...836.5)
    }
}

@Test func aWindowUnderTheClockDoesNotHideUnobstructedAppShortcuts() {
    let bar = CGRect(x: 0, y: 862, width: 1470, height: 60)
    let window = CGRect(x: 800, y: 0, width: 650, height: 900)
    #expect(TopBarReveal.overlaps(pointer: CGPoint(x: 1010, y: 876), bar: bar, window: window))
    #expect(!TopBarReveal.overlaps(pointer: CGPoint(x: 140, y: 876), bar: bar, window: window))
    #expect(!TopBarReveal.overlaps(pointer: CGPoint(x: 1010, y: 915), bar: bar, window: window))
}
