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
