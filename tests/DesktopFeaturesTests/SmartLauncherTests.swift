import DesktopCore
import Foundation
import Testing
@testable import DesktopFeatures

@MainActor
@Suite struct SmartLauncherTests {
    @Test func defaultsFollowEachDesktopAndKeepSixShortcutPositions() throws {
        let name = "SmartLauncherTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SmartLauncherPreferences(defaults: defaults)
        #expect(settings.layout(desktop: 1) == .teaching)
        #expect(settings.layout(desktop: 2) == .development)
        #expect(settings.layout(desktop: 3) == .administration)
        #expect(settings.layout(desktop: 4) == .classic)
        #expect(settings.layout(desktop: nil) == .classic)
        #expect(settings.row(.teaching) == ["Whiteboard", "LMS", "PDFgear", "Calculator", "Class", "Shitbox"])
        #expect(settings.row(.development) == ["ChatGPT", "Codex", "Claude", "GitHub", "Adventure", "Lure Master"])
        #expect(settings.row(.administration) == ["WhatsApp", "Telegram", "Mail", "Calendar", "Drive", "Reminders"])
        #expect(settings.row(.classic) == QuickApps.catalogue.map(\.name))
        for layout in DockWorkspace.allCases {
            let row = settings.row(layout)
            #expect(Set(row).count == StripPins.count)
            for (position, pin) in row.enumerated() {
                #expect(QuickAppShortcut.label(at: position) != nil)
                #expect(DockStickers.filename(for: pin) != nil)
            }
        }
        settings.follow = false
        #expect(settings.layout(desktop: 1) == .classic)
        #expect(!SmartLauncherPreferences(defaults: defaults).follow)
    }

    @Test func exchangeReplaceAndResetPersistPerDesktop() throws {
        let name = "SmartLauncherTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SmartLauncherPreferences(defaults: defaults)
        #expect(settings.put("GitHub", at: 0, on: .development))
        #expect(settings.row(.development)[3] == "ChatGPT")
        #expect(settings.put("Safari", at: 5, on: .development))
        #expect(settings.put("Mail", at: 1, on: .teaching))
        #expect(!settings.put("Mail", at: 1, on: .teaching))
        #expect(!settings.put("Mail", at: 6, on: .teaching))
        #expect(!settings.put("Mail", at: -1, on: .teaching))
        #expect(!settings.put("file:///tmp/student.pdf", at: 2, on: .teaching))
        #expect(!settings.put("https://example.org/", at: 3, on: .teaching))
        let next = SmartLauncherPreferences(defaults: defaults)
        #expect(next.row(.development) == ["GitHub", "Codex", "Claude", "ChatGPT", "Adventure", "Safari"])
        #expect(next.row(.administration) == StripPins.standard(.administration))
        next.reset(.development)
        let reset = SmartLauncherPreferences(defaults: defaults)
        #expect(reset.row(.development) == StripPins.standard(.development))
        #expect(reset.row(.teaching)[1] == "Mail")
    }

    @Test func protectAgainstMalformedRowsAndUntrustedPaths() throws {
        let name = "SmartLauncherTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Array(repeating: "GitHub", count: 6), forKey: "LauncherStrip.pins.Teaching")
        defaults.set(["Safari"], forKey: "LauncherStrip.pins.Development")
        defaults.set(900, forKey: "LauncherStrip.icons")
        let settings = SmartLauncherPreferences(defaults: defaults)
        #expect(settings.row(.teaching) == StripPins.standard(.teaching))
        #expect(settings.row(.development) == StripPins.standard(.development))
        #expect(settings.iconSide == 52)
        #expect(!StripApplications.isApplication(URL(fileURLWithPath: "/tmp/unrelated.file")))
        #expect(!StripApplications.isApplication(try #require(URL(string: "https://example.org/Bad.app"))))
        settings.putApplication(URL(fileURLWithPath: "/tmp/\(UUID().uuidString).app"), at: 1, on: .classic)
        #expect(settings.row(.classic) == StripPins.standard(.classic))
    }

    @Test func compactIsReversibleAndLeavesTextPreferencesIntact() throws {
        let name = "SmartLauncherTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SmartLauncherPreferences(defaults: defaults)
        #expect(settings.gradients && settings.timeOfDay)
        #expect(!settings.animations && !settings.compact)
        settings.icons = 56
        settings.captions = 18
        settings.animations = true
        settings.compact = true
        let next = SmartLauncherPreferences(defaults: defaults)
        #expect(next.iconSide == 44)
        #expect(next.captionSize == 14)
        #expect(next.animations)
        next.compact = false
        #expect(next.iconSide == 56)
        #expect(next.captionSize == 18)
        #expect(next.iconSide + 8 <= TopBarLayout.height)
    }

    @Test func classFilesAndShitboxUseIndependentHandlers() {
        var opened = [String]()
        for pin in ["Shitbox", "Class"] {
            StripApplications.open(pin, inbox: { opened.append("organiser") },
                                   classFiles: { opened.append("class") })
        }
        #expect(opened == ["organiser", "class"])
    }
}
