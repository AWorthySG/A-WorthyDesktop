import DesktopCore
import Foundation
import Testing
@testable import DesktopFeatures

@MainActor @Test func selectingAWorkspacePreservesTheAutomaticChoiceAndSize() throws {
    let suite = "aworthy.workspace.test." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = WorkspacePreferences(defaults: prefs)
    #expect(model.manual == nil)
    #expect(model.size == .large)
    model.manual = .administration
    model.size = .extraLarge
    let next = WorkspacePreferences(defaults: prefs)
    #expect(next.layout == .administration)
    #expect(next.size == .extraLarge)
    next.manual = nil
    #expect(WorkspacePreferences(defaults: prefs).manual == nil)
}

@MainActor @Test func legacyLessonSetupAllowsOnlyExistingLocalFolders() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let parent = file.deletingLastPathComponent()
    for path in [parent.absoluteString, parent.path, file.path, "https://example.com/folder", "file://remote/share"] {
        try JSONEncoder().encode(["classFolder": path]).write(to: file)
        let result = DockModel.savedClassFolder(at: file)
        #expect((result != nil) == (path == parent.absoluteString || path == parent.path))
    }
}

@MainActor @Test func reorderingIsLockedByDefaultLocalToOneLayoutAndResettable() throws {
    let suite = "aworthy.workspace.test." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = WorkspacePreferences(defaults: prefs)
    model.manual = .teaching
    #expect(!model.swap("Chrome", with: .whiteboard))
    model.unlocked = true
    #expect(!model.swap("Mail", with: .whiteboard))
    #expect(model.swap("Chrome", with: .whiteboard))
    #expect(model.orderedTools.first == .chrome)
    model.manual = .development
    #expect(model.orderedTools == DockWorkspace.development.tools)
    model.manual = .teaching
    #expect(model.orderedTools.first == .chrome)
    model.resetOrder()
    #expect(model.orderedTools == DockWorkspace.teaching.tools)
}

@MainActor @Test func oldDockOrdersKeepTheirFirstAssistantSlotUntilTheNextExplicitSwap() throws {
    let suite = "aworthy.workspace.test." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = WorkspacePreferences(defaults: prefs)
    let cases: [(DockWorkspace, [WorkspaceTool], [WorkspaceTool])] = [
        (.teaching, [.teach, .pdf, .chrome, .classFolder, .screenshots, .calculator, .whiteboard],
         [.teach, .pdf, .chrome, .classFolder, .screenshots, .calculator, .whiteboard, .safari]),
        (.administration, [.finder, .telegram, .mail, .calendar, .drive, .reminders, .whatsapp],
         [.finder, .telegram, .mail, .calendar, .drive, .reminders, .whatsapp, .safari]),
        (.development, [.finder, .codex, .claude, .chatGPT, .terminal, .github, .chrome],
         [.finder, .chatGPT, .claude, .terminal, .github, .chrome, .safari]),
        (.development, [.chatGPT, .terminal, .chrome, .codex, .finder, .github, .claude],
         [.chatGPT, .terminal, .chrome, .safari, .finder, .github, .claude])
    ]
    for (layout, old, expected) in cases {
        let key = "DockOrder." + layout.rawValue
        model.manual = layout
        prefs.set(old.map(\.rawValue), forKey: key)
        #expect(model.orderedTools == expected)
        #expect(prefs.stringArray(forKey: key) == old.map(\.rawValue))
    }
    model.unlocked = true
    #expect(model.swap("Safari", with: .chatGPT))
    #expect(WorkspacePreferences(defaults: prefs).orderedTools == [.safari, .terminal, .chrome, .chatGPT, .finder, .github, .claude])
}

@MainActor @Test func malformedDockOrdersFallBackToTheCompleteLayout() throws {
    let suite = "aworthy.workspace.test." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = WorkspacePreferences(defaults: prefs)
    model.manual = .development
    for invalid in [
        ["Finder", "Chrome", "Codex", "Codex", "GitHub", "Terminal", "Claude"],
        ["Finder", "Chrome", "ChatGPT", "GitHub", "Terminal", "Claude", "Mail"],
        ["Finder", "Chrome", "ChatGPT", "Safari", "GitHub", "Terminal", "Terminal"]
    ] {
        prefs.set(invalid, forKey: "DockOrder.Development")
        #expect(model.orderedTools == DockWorkspace.development.tools)
    }
}

@MainActor @Test func fullScreenUpgradeHintIsTemporaryAndDoesNotOverrideAManualChoice() throws {
    let suite = "aworthy.workspace.resume." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let args = ["--desktop-only", "--resume-desktop", "2"]
    let resumed = WorkspacePreferences(defaults: prefs, arguments: args)
    #expect(resumed.layout == .development)
    #expect(resumed.manual == nil)
    for invalid in [[], ["--resume-desktop"], ["--resume-desktop", "4"], ["--resume-desktop", "x"]] {
        #expect(WorkspacePreferences(defaults: prefs, arguments: invalid).desktop == nil)
    }
    resumed.manual = .teaching
    #expect(WorkspacePreferences(defaults: prefs, arguments: args).layout == .teaching)
}
