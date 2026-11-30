import DesktopCore
import Foundation
import Testing

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

private func data(_ text: String) -> Data {
    Data(text.utf8)
}

private struct SimulatedFailure: Error {}

@MainActor private final class MemoryAdapter: SurfaceAdapter {
    var values: [DesktopTarget: Data] = [:]
    var writes: [DesktopTarget] = []
    var rejected: DesktopTarget?
    var failAfterWrite: DesktopTarget?
    var caseInsensitive = false

    func capture(_ target: DesktopTarget) throws -> Data? {
        values[target]
    }

    func validate(_ state: Data?, for target: DesktopTarget) throws {
        if target == rejected { throw SimulatedFailure() }
    }

    func write(_ state: Data?, to target: DesktopTarget) throws {
        writes.append(target)
        values[target] = state
        if target == failAfterWrite {
            failAfterWrite = nil
            throw SimulatedFailure()
        }
    }

    func matches(_ actual: Data?, expected: Data?, for target: DesktopTarget) -> Bool {
        if caseInsensitive, let actual, let expected {
            return String(decoding: actual, as: UTF8.self).lowercased() ==
                String(decoding: expected, as: UTF8.self).lowercased()
        }
        return actual == expected
    }
}

private let wallpaper = DesktopTarget(kind: "test", identifier: "wallpaper")
private let folder = DesktopTarget(kind: "test", identifier: "folder")

@Test @MainActor func readOnlyPreviewAndRestoreRetainInitialStateAcrossThemeSwitch() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let adapter = MemoryAdapter()
    adapter.values[wallpaper] = data("original")
    let first = [
        DesktopChange(target: wallpaper, desired: data("light")),
        DesktopChange(target: folder, desired: data("light"))
    ]
    do {
        let store = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
        #expect(try store.plan(first).map(\.before) == [data("original"), nil])
        #expect(adapter.writes.isEmpty)
        #expect(try store.apply(first).isEmpty)
        #expect(try store.apply([DesktopChange(target: wallpaper, desired: data("dark"))]).isEmpty)
    }
    let restored = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
    #expect(try restored.restoreOriginals().isEmpty)
    #expect(adapter.values[wallpaper] == data("original"))
    #expect(adapter.values[folder] == nil)
    #expect(restored.outstandingTargets.isEmpty)
    #expect(try restored.restoreOriginals().isEmpty)
}

@Test @MainActor func preflightFailureMakesNoWrites() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let adapter = MemoryAdapter()
    let store = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
    adapter.rejected = folder
    #expect(throws: SimulatedFailure.self) {
        _ = try store.apply([
            DesktopChange(target: wallpaper, desired: data("light")),
            DesktopChange(target: folder, desired: data("light"))
        ])
    }
    #expect(adapter.writes.isEmpty)
}

@Test @MainActor func reviewedPlansCheckCanonicalStateAndNewTargetsRequireTheirExpectedBaseline() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let adapter = MemoryAdapter()
    adapter.caseInsensitive = true
    adapter.values[wallpaper] = data("existing")
    let store = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
    let changes = [DesktopChange(target: wallpaper, desired: data("new"))]
    let preview = try store.plan(changes)
    adapter.values[wallpaper] = data("changed")
    #expect(throws: DesktopTransactionError.self) { _ = try store.apply(changes, reviewing: preview) }
    let initialIcon = DesktopChange(target: folder, desired: data("icon"), precondition: .unchanged(nil))
    adapter.values[folder] = data("external")
    #expect(throws: DesktopTransactionError.self) { _ = try store.apply([initialIcon]) }
    #expect(adapter.writes.isEmpty)

    adapter.values[wallpaper] = data("EXISTING")
    #expect(try store.apply(changes, reviewing: preview).isEmpty)
    #expect(try store.plan(changes).isEmpty)
    #expect(adapter.writes == [wallpaper])
}

@Test @MainActor func partialApplyRollsBackWritesInReverseOrder() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let adapter = MemoryAdapter()
    adapter.values[wallpaper] = data("original")
    adapter.failAfterWrite = folder
    let store = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
    let issues = try store.apply([
        DesktopChange(target: wallpaper, desired: data("light")),
        DesktopChange(target: folder, desired: data("light"))
    ])
    #expect(issues.map(\.target) == [folder])
    #expect(adapter.writes == [wallpaper, folder, folder, wallpaper])
    #expect(adapter.values[wallpaper] == data("original"))
    #expect(adapter.values[folder] == nil)
    #expect(store.outstandingTargets.isEmpty)
    #expect(store.pendingRecoveryTargets.isEmpty)
}

@Test @MainActor func recoveryReadsCrashWindowAndPreservesUnrelatedChanges() throws {
    struct Fixture: Encodable {
        struct Step: Encodable {
            let target: DesktopTarget
            let before: Data
            let desired: Data
            let attempted: Bool
        }

        let version = 1
        let baselines: [String] = []
        let journal: [Step]
    }

    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let before = data("original")
    let after = data("light")
    let fixture = Fixture(journal: [
        .init(target: wallpaper, before: before, desired: after, attempted: true),
        .init(target: folder, before: before, desired: after, attempted: true)
    ])
    try JSONEncoder().encode(fixture).write(to: directory.appendingPathComponent("recovery.json"))
    let adapter = MemoryAdapter()
    adapter.values = [wallpaper: after, folder: data("external")]
    let store = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
    #expect(try store.recover().map(\.target) == [folder])
    #expect(adapter.writes == [wallpaper])
    #expect(adapter.values[wallpaper] == before)
    #expect(adapter.values[folder] == data("external"))
    #expect(store.pendingRecoveryTargets == [folder])
    adapter.values[folder] = before
    #expect(try store.recover().isEmpty)
    #expect(adapter.writes == [wallpaper])
    #expect(store.pendingRecoveryTargets.isEmpty)
}

@Test @MainActor func restoreLeavesOutsideChangesForReview() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let adapter = MemoryAdapter()
    adapter.values[wallpaper] = data("original")
    let store = try DesktopTransactionStore(directory: directory, adapters: ["test": adapter])
    #expect(try store.apply([DesktopChange(target: wallpaper, desired: data("light"))]).isEmpty)
    adapter.values[wallpaper] = data("external")
    #expect(try store.restoreOriginals().map(\.target) == [wallpaper])
    #expect(adapter.values[wallpaper] == data("external"))
    #expect(adapter.writes == [wallpaper])
    #expect(store.outstandingTargets == [wallpaper])
}

@Test @MainActor func twoStoresCannotShareAnActiveJournal() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = try DesktopTransactionStore(directory: directory, adapters: [:])
    _ = withExtendedLifetime(first) {
        #expect(throws: DesktopTransactionError.self) {
            _ = try DesktopTransactionStore(directory: directory, adapters: [:])
        }
    }
}

@Test func themeValidationRejectsMissingRolesAndUnsafeAssetLocations() throws {
    let light = ThemePalette(colors: Dictionary(uniqueKeysWithValues: ThemePack.requiredTokens.map { ($0, "#FAF6EE") }))
    let dark = ThemePalette(colors: Dictionary(uniqueKeysWithValues: ThemePack.requiredTokens.map { ($0, "rgba(34,48,74,0.14)") }))
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let valid = ThemePack(id: "education", name: "Education", light: light, dark: dark)
    let manifest = directory.appendingPathComponent(ThemePack.manifestName)
    try JSONEncoder().encode(valid).write(to: manifest)
    #expect(try ThemePack.load(from: directory) == valid)
    #expect(valid.palette(for: .dark)["ink"]?.opacity == 0.14)
    #expect(ThemeColor("#ff00ff80")?.opacity == 128.0 / 255)
    #expect(ThemeColor("rgba(0,0,0,nan)") == nil)

    let missing = ThemePack(id: "education", name: "Education", light: light, dark: .init(colors: [:]))
    #expect(throws: ThemePackError.self) { try missing.validate() }
    let traversal = ThemePack(id: "education", name: "Education", light: light, dark: dark, assets: ["wallpaper": "../wall.png"])
    #expect(throws: ThemePackError.self) { try traversal.validate() }

    let outside = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: outside) }
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aNFAAAAAASUVORK5CYII="))
    let outsideAsset = outside.appendingPathComponent("light.png")
    try png.write(to: outsideAsset)
    let localAsset = directory.appendingPathComponent("light.png")
    let pack = ThemePack(id: "education", name: "Education", light: light, dark: dark, assets: ["wallpaper": "light.png"])
    try JSONEncoder().encode(pack).write(to: manifest)
    try FileManager.default.createSymbolicLink(at: localAsset, withDestinationURL: outsideAsset)
    #expect(throws: ThemePackError.self) { try ThemePack.load(from: directory) }
    try FileManager.default.removeItem(at: localAsset)
    try data("pretends to be an image").write(to: localAsset)
    #expect(throws: ThemePackError.self) { try ThemePack.load(from: directory) }
    try png.write(to: localAsset)
    #expect(try ThemePack.load(from: directory).assetURL("wallpaper", in: directory)?.lastPathComponent == "light.png")

    let sticker = directory.appendingPathComponent("reading.webp")
    let stickerPack = ThemePack(id: "education", name: "Education", light: light, dark: dark,
                                assets: ["sticker-reading": "reading.webp"])
    try JSONEncoder().encode(stickerPack).write(to: manifest)
    try Data([82, 73, 70, 70, 30, 0, 0, 0] + Array("WEBPVP8L".utf8)).write(to: sticker)
    #expect(try ThemePack.load(from: directory).assetURL("sticker-reading", in: directory) == sticker)
    try Data([82, 73, 70, 70, 30, 0, 0, 0] + Array("WAVEVP8L".utf8)).write(to: sticker)
    #expect(throws: ThemePackError.self) { try ThemePack.load(from: directory) }
}
