import DesktopCore
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_796_200_500)   // 2 Dec 2026
private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

@Test func onlyScreenshotsAndRecordingsAreTidied() {
    #expect(DesktopTidy.isCapture("Screenshot 2026-12-02 at 10.35.12 AM.png"))
    #expect(DesktopTidy.isCapture("Screen Shot 2019-01-01 at 9.00.00 AM.png"))
    #expect(DesktopTidy.isCapture("Screen Recording 2026-11-30 at 8.00.00 PM.mov"))
    #expect(!DesktopTidy.isCapture("Lesson plan.docx"))
    #expect(!DesktopTidy.isCapture("Screenshots"))                 // a folder of that name is left alone
    #expect(!DesktopTidy.isCapture("My Screenshot 1.png"))
}

@Test func capturesGoIntoMonthFoldersExceptTheVeryRecent() {
    let items: [(name: String, created: Date)] = [
        ("Screenshot B.png", now - 3 * 86_400),
        ("Notes.pdf", now - 40 * 86_400),
        ("Screenshot A.png", now - 40 * 86_400),
        ("Screenshot just now.png", now - 60),
    ]
    let moves = DesktopTidy.plan(items, now: now, calendar: utc)
    #expect(moves == [DesktopTidy.Move(name: "Screenshot A.png", folder: "2026-10"),
                      DesktopTidy.Move(name: "Screenshot B.png", folder: "2026-11")])
}

@Test func movedFilesNeverOverwriteOthers() {
    #expect(DesktopTidy.uniqueName("Shot.png", taken: []) == "Shot.png")
    #expect(DesktopTidy.uniqueName("Shot.png", taken: ["Shot.png"]) == "Shot 2.png")
    #expect(DesktopTidy.uniqueName("Shot.png", taken: ["Shot.png", "Shot 2.png"]) == "Shot 3.png")
    #expect(DesktopTidy.uniqueName("Recording", taken: ["Recording"]) == "Recording 2")
}
