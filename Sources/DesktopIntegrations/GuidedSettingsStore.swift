import AppKit
import Darwin
import Foundation

public enum GuidedSetting: String, Codable, CaseIterable, Identifiable, Sendable {
    case dockPosition, dockAutoHide, dockMagnification, dockRecentApps, menuBarAutoHide, menuBarSpotlight, wallpaperAllSpaces

    public var id: Self { self }

    public var title: String {
        switch self {
        case .dockPosition: "Position on screen"
        case .dockAutoHide: "Automatically hide and show the Dock"
        case .dockMagnification: "Magnification"
        case .dockRecentApps: "Show suggested and recent apps in Dock"
        case .menuBarAutoHide: "Automatically hide and show the menu bar"
        case .menuBarSpotlight: "Show Spotlight in the menu bar"
        case .wallpaperAllSpaces: "Show wallpaper on all Spaces"
        }
    }

    public var settingsPath: String {
        switch self {
        case .dockPosition, .dockAutoHide, .dockMagnification, .dockRecentApps:
            "System Settings › Desktop & Dock"
        case .menuBarAutoHide, .menuBarSpotlight:
            "System Settings › Menu Bar"
        case .wallpaperAllSpaces:
            "System Settings › Wallpaper › Show on all Spaces"
        }
    }

    public var choices: [String] {
        switch self {
        case .dockPosition: ["Left", "Bottom", "Right"]
        case .menuBarAutoHide: ["Always", "On Desktop Only", "In Full Screen Only", "Never"]
        default: ["On", "Off"]
        }
    }

    public var suggestedValue: String {
        switch self {
        case .dockPosition: "Bottom"
        case .dockAutoHide, .dockMagnification, .wallpaperAllSpaces: "On"
        case .dockRecentApps, .menuBarSpotlight: "Off"
        case .menuBarAutoHide: "In Full Screen Only"
        }
    }
}

public enum GuidedSettingStage: String, Codable, Sendable {
    case baselineSaved, applied, restored
}

public struct GuidedSettingRecord: Codable, Equatable, Identifiable, Sendable {
    public let setting: GuidedSetting
    public let original: String
    public let proposed: String
    public let stage: GuidedSettingStage

    public var id: GuidedSetting { setting }
}

/// Records user-observed values. The user changes and checks the native settings in System Settings.
@MainActor
public final class GuidedSettingsStore {
    private let directory: URL
    private var journalURL: URL { directory.appendingPathComponent("guided-settings.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func records() throws -> [GuidedSettingRecord] {
        let data: Data
        do {
            data = try Data(contentsOf: journalURL)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            error.code == NSFileReadNoSuchFileError {
            return []
        }
        let journal = try JSONDecoder().decode(GuidedJournal.self, from: data)
        guard journal.version == 1,
              Set(journal.records.map(\.setting)).count == journal.records.count,
              journal.records.allSatisfy({
                  $0.setting.choices.contains($0.original) && $0.setting.choices.contains($0.proposed)
              }) else {
            throw IntegrationFailure.invalidSnapshot
        }
        return journal.records
    }

    public func saveBaseline(for setting: GuidedSetting, observed: String, desired: String? = nil) throws {
        let proposed = desired ?? setting.suggestedValue
        guard setting.choices.contains(observed), setting.choices.contains(proposed) else {
            throw IntegrationFailure.blocked("Select the exact current value shown in System Settings.")
        }
        var records = try records()
        if let existing = records.first(where: { $0.setting == setting }), existing.stage != .restored {
            guard existing.original == observed, existing.proposed == proposed else {
                throw IntegrationFailure.blocked("Restore this setting to its saved original value before making a new change.")
            }
            return
        }
        records.removeAll { $0.setting == setting }
        let stage: GuidedSettingStage = observed == proposed ? .restored : .baselineSaved
        records.append(GuidedSettingRecord(setting: setting, original: observed, proposed: proposed, stage: stage))
        try persist(records)
    }

    public func verifyApplied(for setting: GuidedSetting, observed: String) throws {
        try verify(setting, observed: observed, restoring: false)
    }

    public func verifyRestored(for setting: GuidedSetting, observed: String) throws {
        try verify(setting, observed: observed, restoring: true)
    }

    public func openSystemSettings() throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences"),
              NSWorkspace.shared.open(url) else {
            throw IntegrationFailure.blocked("Open System Settings and select the indicated pane.")
        }
    }

    private func verify(_ setting: GuidedSetting, observed: String, restoring: Bool) throws {
        var records = try records()
        guard let index = records.firstIndex(where: { $0.setting == setting }) else {
            throw IntegrationFailure.blocked("Save the original value before changing this setting.")
        }
        let record = records[index]
        let expected = restoring ? record.original : record.proposed
        guard observed == expected else {
            throw IntegrationFailure.blocked("The value shown in System Settings differs from the recorded value. Review it before confirming.")
        }
        guard restoring || record.stage != .restored else {
            throw IntegrationFailure.blocked("Save a new baseline before applying another change.")
        }
        records[index] = GuidedSettingRecord(
            setting: setting, original: record.original, proposed: record.proposed,
            stage: restoring ? .restored : .applied
        )
        try persist(records)
    }

    private func persist(_ records: [GuidedSettingRecord]) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let data = try JSONEncoder().encode(GuidedJournal(version: 1, records: records))
        try data.write(to: journalURL, options: .atomic)
        // Application Support is private; keep the individual journal private as well.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journalURL.path)
    }
}

private struct GuidedJournal: Codable {
    let version: Int
    let records: [GuidedSettingRecord]
}
