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
