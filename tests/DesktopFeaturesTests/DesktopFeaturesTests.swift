import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import DesktopCore
@testable import DesktopFeatures

@MainActor
@Test func launcherAndCompanionRestoreThePersistedOriginal() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let sprite = try makeSprite(at: directory)
    let app = try makeApplication(in: directory, id: "com.example.sample", name: "Sample")
    let controller = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)

    try controller.addApplications([app, app])
    let entry = try #require(controller.applications.first)
    #expect(controller.applications.count == 1)
    let launchURL = try #require(entry.applicationURL())
    let originalIdentity = try #require(LauncherEntry.fileIdentity(app))
    #expect(LauncherEntry.fileIdentity(launchURL) == originalIdentity)
    controller.setThemeIcon(sprite)
    controller.useThemeIcon(for: entry)
    controller.toggleFavorite(entry)
    controller.setMenuBarVisible(true)
    controller.setTopBarVisible(true)
    controller.setMascotVisible(true)
    controller.setMascotCorner(.topLeft)
    controller.launch(entry)
    #expect(controller.lastError != nil)

    let reopened = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)
    #expect(reopened.menuBarVisible)
    #expect(reopened.topBarVisible)
    #expect(reopened.mascotVisible)
    #expect(reopened.mascotCorner == .topLeft)
    #expect(reopened.applications.first?.favorite == true)
    #expect(reopened.applications.first?.icon != nil)

    try reopened.restoreOriginals()
    let restored = DesktopFeaturesController(storageURL: file, spriteURL: sprite, demoMode: true)
    #expect(!restored.menuBarVisible)
    #expect(!restored.topBarVisible)
    #expect(!restored.mascotVisible)
    #expect(restored.mascotCorner == .bottomRight)
    #expect(restored.applications.isEmpty)
}

@MainActor
@Test func companionStickerSurvivesReopeningAndRestoresTheDefault() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let art = try makeSprite(at: directory)
    let stickerURLs = ["sticker-reading": art, "sticker-cheer": art]
    let oldPreferences: [String: Any] = [
        "menuBarVisible": false,
        "mascotVisible": false,
        "mascotCorner": "bottomRight",
        "applications": [],
    ]
    try JSONSerialization.data(withJSONObject: [
        "version": 1, "original": oldPreferences, "current": oldPreferences,
    ]).write(to: file)
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true, stickerURLs: stickerURLs)

    #expect(controller.lastError == nil)
    #expect(!controller.topBarVisible)
    #expect(controller.availableMascotStickers == [.reading, .cheer])
    #expect(controller.mascotSticker == .reading)
    #expect(controller.mascotPreviewImage != nil)
    controller.setMascotSticker(.cheer)
    #expect(controller.mascotSticker == .cheer)
    controller.setStickerURLs(["sticker-reading": art])
    #expect(controller.mascotSticker == .reading)
    controller.setStickerURLs(stickerURLs)
    #expect(controller.mascotSticker == .cheer)

    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true, stickerURLs: stickerURLs)
    #expect(reopened.mascotSticker == .cheer)
    try reopened.restoreOriginals()
    #expect(reopened.mascotSticker == .reading)
    #expect(!reopened.hasChangesToRestore)
}

@MainActor
@Test func invalidApplicationBatchPreservesEarlierLauncherState() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let original = try makeApplication(in: directory, id: "com.example.first", name: "First")
    let candidate = try makeApplication(in: directory, id: "com.example.second", name: "Second")
    let invalid = directory.appending(path: "missing.app")
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)

    try controller.addApplications([original])
    #expect(throws: (any Error).self) { try controller.addApplications([candidate, invalid]) }
    #expect(controller.applications.map(\.name) == ["First"])
    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(reopened.applications.map(\.name) == ["First"])
}

@MainActor
@Test func unreadableSettingsRemainAvailableForRecovery() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let invalid = Data("unreadable settings".utf8)
    try invalid.write(to: file)

    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(controller.lastError != nil)
    controller.setMenuBarVisible(true)
    #expect(!controller.menuBarVisible)
    #expect(throws: (any Error).self) { try controller.restoreOriginals() }
    #expect(try Data(contentsOf: file) == invalid)
}

private func makeTestDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "AWorthyDesktopFeatures-\(UUID().uuidString)", directoryHint: .isDirectory)
        .standardizedFileURL
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func makeApplication(in directory: URL, id: String, name: String) throws -> URL {
    let app = directory.appending(path: "\(name).app", directoryHint: .isDirectory)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist: [String: String] = [
        "CFBundleIdentifier": id,
        "CFBundlePackageType": "APPL",
        "CFBundleDisplayName": name,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appending(path: "Info.plist"))
    return app
}

private func makeSprite(at directory: URL) throws -> URL {
    let file = directory.appending(path: "sprite.png")
    let context = try #require(CGContext(
        data: nil, width: 1536, height: 2288, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    let pixels = try #require(context.makeImage())
    let image = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(image, pixels, nil)
    try #require(CGImageDestinationFinalize(image))
    return file
}

@MainActor
@Test func shortcutsModesAndEverydaySettingsPersistAndRestore() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let folder = directory.appending(path: "To mark", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let document = directory.appending(path: "Syllabus.pdf")
    try Data("%PDF".utf8).write(to: document)
    let first = try makeApplication(in: directory, id: "com.example.first", name: "First")
    let second = try makeApplication(in: directory, id: "com.example.second", name: "Second")
    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)

    try controller.addApplications([first, second])
    try controller.addShortcut(at: folder, kind: .folder)
    try controller.addShortcut(at: folder, kind: .folder)
    try controller.addShortcut(at: document, kind: .document)
    try controller.addWebsite(name: "LMS", address: "lms.example.org")
    #expect(controller.shortcuts.map(\.name) == ["To mark", "Syllabus.pdf", "LMS"])
    #expect(throws: ShortcutError.notAFolder) { try controller.addShortcut(at: document, kind: .folder) }
    #expect(throws: ShortcutError.notADocument) { try controller.addShortcut(at: folder, kind: .document) }

    // Saving a mode records favourites; activating another mode replaces them.
    let marking = try #require(controller.modes.first { $0.name == "Marking" })
    let teaching = try #require(controller.modes.first { $0.name == "Teaching" })
    var requested: [ModeAppearance] = []
    controller.onModeAppearance = { requested.append($0) }
    controller.activateMode(marking.id)
    let firstEntry = try #require(controller.applications.first { $0.name == "First" })
    controller.toggleFavorite(firstEntry)
    controller.setShortcut(controller.shortcuts[2], visible: false, inMode: marking.id)
    controller.updateMode(marking.id)
    controller.activateMode(teaching.id)
    #expect(controller.applications.allSatisfy { !$0.favorite })
    #expect(controller.visibleShortcuts.count == 3)
    controller.activateMode(marking.id)
    #expect(controller.applications.filter(\.favorite).map(\.name) == ["First"])
    #expect(controller.visibleShortcuts.map(\.name) == ["To mark", "Syllabus.pdf"])
    #expect(requested == [.light, .light, .light])

    // Hiding the last visible shortcut is refused because an empty list means "show all".
    controller.setShortcut(controller.shortcuts[0], visible: false, inMode: marking.id)
    controller.setShortcut(controller.shortcuts[1], visible: false, inMode: marking.id)
    #expect(controller.lastError != nil)
    #expect(controller.visibleShortcuts.count == 1)

    controller.setLauncherHotkey(.optionSpace)
    controller.setLaunchAtLogin(true)
    controller.setAgendaVisible(true)

    let reopened = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(reopened.launcherHotkey == .optionSpace)
    #expect(reopened.launchAtLogin)
    #expect(reopened.agendaVisible)
    #expect(reopened.activeMode?.id == marking.id)
    #expect(reopened.shortcuts.count == 3)

    try reopened.restoreOriginals()
    let restored = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(restored.launcherHotkey == nil)
    #expect(!restored.launchAtLogin)
    #expect(!restored.agendaVisible)
    #expect(restored.activeMode == nil)
    #expect(restored.shortcuts.isEmpty)
    #expect(restored.modes == WorkMode.defaults)
}

@MainActor
@Test func preferencesSavedBeforeVersionZeroPointTwoStillLoad() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let preferences: [String: Any] = [
        "menuBarVisible": true, "mascotVisible": false, "mascotCorner": "bottomRight", "applications": [],
    ]
    let stored: [String: Any] = ["version": 1, "original": preferences, "current": preferences]
    try JSONSerialization.data(withJSONObject: stored).write(to: file)

    let controller = DesktopFeaturesController(storageURL: file, demoMode: true)
    #expect(controller.lastError == nil)
    #expect(controller.menuBarVisible)
    #expect(controller.launcherHotkey == nil && !controller.launchAtLogin && !controller.agendaVisible)
    #expect(controller.shortcuts.isEmpty && controller.modes == WorkMode.defaults)
}

@MainActor
@Test func shortcutsAddedAfterSavingAModeStayVisible() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "features.json"), demoMode: true)
    try controller.addWebsite(name: "LMS", address: "lms.example.org")
    try controller.addWebsite(name: "Drive", address: "drive.google.com")
    let marking = try #require(controller.modes.first { $0.name == "Marking" })
    let teaching = try #require(controller.modes.first { $0.name == "Teaching" })

    // Saving with every shortcut visible keeps the mode on "show all".
    controller.activateMode(teaching.id)
    controller.updateMode(teaching.id)
    #expect(controller.activeMode?.shortcuts.isEmpty == true)

    // A mode with an explicit list still shows shortcuts added later.
    controller.activateMode(marking.id)
    controller.setShortcut(controller.shortcuts[1], visible: false, inMode: marking.id)
    try controller.addWebsite(name: "Mark scheme", address: "schemes.example.org")
    #expect(controller.visibleShortcuts.map(\.name) == ["LMS", "Mark scheme"])
    controller.activateMode(teaching.id)
    #expect(controller.visibleShortcuts.count == 3)
}

@MainActor
@Test func desktopLogoFollowsThemeArtworkAndRestoresOff() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "features.json")
    let art = try makeSprite(at: directory)
    let controller = DesktopFeaturesController(storageURL: file, spriteURL: art, demoMode: true)
    #expect(!controller.watermarkVisible)
    #expect(!controller.watermarkAvailable)

    controller.setBrandArtwork(mark: art, watermark: art)
    #expect(controller.watermarkAvailable)
    controller.setBrandArtwork(mark: nil, watermark: directory.appending(path: "missing.png"))
    #expect(!controller.watermarkAvailable)

    controller.setWatermarkVisible(true)
    let reopened = DesktopFeaturesController(storageURL: file, spriteURL: art, demoMode: true)
    #expect(reopened.watermarkVisible)
    try reopened.restoreOriginals()
    #expect(!DesktopFeaturesController(storageURL: file, spriteURL: art, demoMode: true).watermarkVisible)
}

@Test func desktopLogoSitsInTheLeftColumnAndFitsTheDisplay() {
    let wide = WatermarkPresentation.logoFrame(for: NSSize(width: 931, height: 232),
                                               in: NSRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(wide.width == 210)
    #expect(wide.minX > 0 && wide.maxX < 250)
    #expect(abs(wide.midX - 125) <= 1 && abs(wide.midY - 300) <= 1)

    // A tall logo is limited by height so it never covers most of the screen.
    let tall = WatermarkPresentation.logoFrame(for: NSSize(width: 100, height: 800),
                                               in: NSRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(tall.height == 240)
    #expect(abs(tall.midX - 125) <= 1)

    #expect(WatermarkPresentation.logoFrame(for: .zero, in: NSRect(x: 0, y: 0, width: 10, height: 10)) == .zero)
}

@MainActor
@Test func calendarSwitchesWorkModesOnlyWhenTheScheduleChanges() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let lesson = AgendaEvent(title: "Ava AMath", start: start, end: start + 3600)
    let marking = AgendaEvent(title: "Marking prelims", start: start + 3600, end: start + 7200)

    controller.evaluateLessons(events: [lesson], at: start + 60)
    #expect(controller.activeMode == nil)   // off until turned on

    controller.setAutoModes(true)
    controller.evaluateLessons(events: [lesson, marking], at: start + 60)
    #expect(controller.activeMode?.name == "Teaching")

    // A mode picked by hand holds while the schedule stays the same.
    let personal = try #require(controller.modes.first { $0.name == "Personal" })
    controller.activateMode(personal.id)
    controller.evaluateLessons(events: [lesson, marking], at: start + 120)
    #expect(controller.activeMode?.name == "Personal")

    controller.evaluateLessons(events: [lesson, marking], at: start + 3700)
    #expect(controller.activeMode?.name == "Marking")
    controller.evaluateLessons(events: [lesson, marking], at: start + 7300)
    #expect(controller.activeMode?.name == "Personal")

    let reopened = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    #expect(reopened.autoModes)
    try reopened.restoreOriginals()
    #expect(!DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true).autoModes)
}

@MainActor
@Test func lessonsAreNudgedOnceAndMatchedToStudentFolders() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let students = directory.appending(path: "02 Students", directoryHint: .isDirectory)
    for name in ["Ava", "Mia Lee", ".hidden"] {
        try FileManager.default.createDirectory(at: students.appending(path: name), withIntermediateDirectories: true)
    }
    try Data().write(to: students.appending(path: "invoice.pdf"))
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    #expect(controller.studentFoldersRoot == nil)   // demo mode never falls back to iCloud Drive
    controller.setStudentFoldersRoot(students)
    #expect(Set(controller.studentFolders.keys) == ["Ava", "Mia Lee"])

    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let lesson = AgendaEvent(title: "Lesson: mia lee English", start: start, end: start + 3600)
    #expect(controller.folder(for: lesson)?.lastPathComponent == "Mia Lee")
    #expect(controller.folder(for: AgendaEvent(title: "Staff meeting", start: start, end: start)) == nil)

    #expect(controller.evaluateLessons(events: [lesson], at: start - 120).isEmpty)   // nudges off
    controller.setLessonNudges(true)
    #expect(controller.evaluateLessons(events: [lesson], at: start - 120) == [lesson])
    #expect(controller.evaluateLessons(events: [lesson], at: start - 60).isEmpty)
}

/// Plays the Claude API: returns scripted replies in order and records each request body.
final class ScriptedClaude: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replies: [String] = []
    nonisolated(unsafe) static var bodies: [[String: Any]] = []
    nonisolated(unsafe) static var headers: [[String: String]] = []

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.anthropic.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 1 << 20)
            let count = stream.read(&buffer, maxLength: buffer.count)
            data = Data(buffer.prefix(max(0, count)))
            stream.close()
        }
        Self.bodies.append((data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:])
        Self.headers.append(request.allHTTPHeaderFields ?? [:])
        let reply = Self.replies.isEmpty ? #"{"stop_reason":"end_turn","content":[]}"# : Self.replies.removeFirst()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
@Test func assistantRunsToolsAsksBeforeChangesAndSendsResultsBack() async throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let controller = DesktopFeaturesController(storageURL: directory.appending(path: "f.json"), demoMode: true)
    let folderName = "assistant-test-\(UUID().uuidString)"
    ScriptedClaude.replies = [
        #"{"stop_reason":"tool_use","content":[{"type":"thinking","thinking":"","signature":"s1"},{"type":"tool_use","id":"toolu_1","name":"switch_work_mode","input":{"mode":"marking"}}]}"#,
        #"{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"toolu_2","name":"create_folder","input":{"parent":"~","name":"\#(folderName)"}}]}"#,
        #"{"stop_reason":"end_turn","content":[{"type":"text","text":"Switched to Marking. I did not create the folder."}]}"#,
    ]
    ScriptedClaude.bodies = []
    ScriptedClaude.headers = []
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ScriptedClaude.self]
    let session = AssistantSession(controller: controller)
    session.urlSession = URLSession(configuration: configuration)
    session.readKey = { "test-key" }

    session.send("start marking and make a folder")
    // The create_folder step must wait for a decision.
    for _ in 0..<200 where session.approval == nil { try await Task.sleep(for: .milliseconds(10)) }
    let approval = try #require(session.approval)
    #expect(approval.summary.contains(folderName))
    #expect(controller.activeMode?.name == "Marking")       // switching modes needs no approval
    session.decide(false)
    for _ in 0..<200 where session.working { try await Task.sleep(for: .milliseconds(10)) }

    #expect(!FileManager.default.fileExists(atPath: URL.homeDirectory.appending(path: folderName).path))
    #expect(session.entries.map(\.kind) == [.user, .action, .action, .assistant])
    #expect(session.entries.last?.text == "Switched to Marking. I did not create the folder.")
    #expect(ScriptedClaude.bodies.count == 3)
    #expect(ScriptedClaude.headers.first?["x-api-key"] == "test-key")

    // Each follow-up carries the previous assistant turn unchanged and a result for every tool call.
    let second = try #require(ScriptedClaude.bodies[1]["messages"] as? [[String: Any]])
    #expect(second.map { $0["role"] as? String } == ["user", "assistant", "user"])
    let firstReply = try #require(second[1]["content"] as? [[String: Any]])
    #expect(firstReply.first?["signature"] as? String == "s1")
    let results = try #require(second[2]["content"] as? [[String: Any]])
    #expect(results.first?["tool_use_id"] as? String == "toolu_1" && results.first?["is_error"] as? Bool == false)
    let third = try #require(ScriptedClaude.bodies[2]["messages"] as? [[String: Any]])
    let declined = try #require((third.last?["content"] as? [[String: Any]])?.first)
    #expect(declined["tool_use_id"] as? String == "toolu_2")
    #expect((declined["content"] as? String)?.contains("declined") == true)
}

@MainActor
@Test func assistantNeedsAKeyBeforeSendingAnything() {
    let controller = DesktopFeaturesController(storageURL: nil, demoMode: true)
    let session = AssistantSession(controller: controller)
    session.readKey = { nil }
    session.send("open my timetable")
    #expect(!session.working)
    #expect(session.entries.map(\.kind) == [.failure])
}
