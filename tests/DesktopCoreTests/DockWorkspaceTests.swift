import DesktopCore
import Foundation
import Testing

@Test func layoutsMatchTheFirstThreeDesktopsOnly() {
    #expect(DockWorkspace.automatic(desktop: 1).tools == [.whiteboard, .pdf, .chrome, .classFolder, .screenshots, .calculator, .teach, .safari])
    #expect(DockWorkspace.automatic(desktop: 2).tools == [.chatGPT, .claude, .chrome, .safari, .terminal, .github, .finder])
    #expect(DockWorkspace.automatic(desktop: 3).tools == [.whatsapp, .telegram, .mail, .calendar, .drive, .reminders, .finder, .safari])
    for desktop in [0, 4, 56, nil] as [Int?] {
        #expect(DockWorkspace.automatic(desktop: desktop) == .classic)
    }
}

@Test func assistantMenusExposeEachAppOnceAndKeepSafariDirect() {
    #expect(WorkspaceTool.chatGPT.menuMembers == [.chatGPT, .codex])
    #expect(WorkspaceTool.claude.menuMembers == [.claude, .claudeDuet])
    #expect(WorkspaceTool.safari.menuMembers == [.safari])
    let members = DockWorkspace.development.tools.flatMap(\.menuMembers)
    #expect(Set(members).count == members.count)
    #expect(WorkspaceTool.safari.bundleIDs == ["com.apple.Safari"])
    #expect(WorkspaceTool.claudeDuet.bundleIDs == ["com.anthropic.aibo.macOS"])
    #expect(WorkspaceTool.codex.bundleIDs == ["com.openai.codex"])
    #expect(Set(WorkspaceTool.codex.bundleIDs).isDisjoint(with: WorkspaceTool.chatGPT.bundleIDs))
    #expect(WorkspaceTool.chatGPT.website?.host() == "chatgpt.com")
}

@Test func everySizeFitsTheMacWithoutShrinkingAsExtraAppsLaunch() {
    for size in DockReadingSize.allCases {
        #expect(size.capacity(screenWidth: 1470, hasBin: true) == (size == .extraLarge ? 7 : 8))
        #expect(size.font >= 16)
        for width in [640, 800, 1024, 1280, 1470, 1920] as [CGFloat] {
            for bin in [true, false] {
                let visible = size.capacity(screenWidth: width, hasBin: bin)
                let slots = visible + (bin ? 3 : 2)
                #expect(CGFloat(slots) * (size.width + 8) + 48 <= width)
                #expect(visible <= 8)
                #expect(visible >= 0)
            }
        }
    }
}
