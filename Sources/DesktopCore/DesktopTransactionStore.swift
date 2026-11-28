import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct DesktopTarget: Codable, Hashable, Sendable {
    public let kind: String
    public let identifier: String

    public init(kind: String, identifier: String) {
        self.kind = kind
        self.identifier = identifier
    }
}

public enum DesktopPrecondition: Codable, Equatable, Sendable {
    case unchanged(Data?)
}

public struct DesktopChange: Codable, Equatable, Sendable {
    public let target: DesktopTarget
    public let desired: Data?
    public let precondition: DesktopPrecondition?

    public init(target: DesktopTarget, desired: Data?, precondition: DesktopPrecondition? = nil) {
        self.target = target
        self.desired = desired
        self.precondition = precondition
    }
}

public struct DesktopPlannedChange: Equatable, Sendable {
    public let target: DesktopTarget
    public let before: Data?
    public let desired: Data?
}

public struct DesktopIssue: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let target: DesktopTarget
    public let message: String

    public init(target: DesktopTarget, message: String) {
        id = UUID()
        self.target = target
        self.message = message
    }
}

@MainActor public protocol SurfaceAdapter {
    func capture(_ target: DesktopTarget) throws -> Data?
    func validate(_ state: Data?, for target: DesktopTarget) throws
    func write(_ state: Data?, to target: DesktopTarget) throws
    func matches(_ actual: Data?, expected: Data?, for target: DesktopTarget) -> Bool
}

public extension SurfaceAdapter {
    func validate(_ state: Data?, for target: DesktopTarget) throws {}

    func matches(_ actual: Data?, expected: Data?, for target: DesktopTarget) -> Bool {
        actual == expected
    }
}

public enum DesktopTransactionError: LocalizedError, Sendable {
    case storeInUse
    case invalidStore
    case pendingRecovery
    case invalidTarget(DesktopTarget)
    case duplicateTarget(DesktopTarget)
    case adapterUnavailable(DesktopTarget)
    case externalChange(DesktopTarget)
    case stalePreview
    case unverifiedWrite(DesktopTarget)

    public var errorDescription: String? {
        switch self {
        case .storeInUse: "Another A-Worthy Desktop instance already owns the recovery store."
        case .invalidStore: "The recovery store is unreadable or uses an unsupported format."
        case .pendingRecovery: "Finish recovering the previous operation before applying new changes."
        case let .invalidTarget(target): "This change has an invalid target (\(target.kind))."
        case let .duplicateTarget(target): "There is more than one change for \(target.kind)."
        case let .adapterUnavailable(target): "The integration for \(target.kind) is unavailable."
        case let .externalChange(target): "\(target.kind) changed outside A-Worthy Desktop. Review it before trying again."
        case .stalePreview: "The preview is out of date. Preview the change again."
        case let .unverifiedWrite(target): "The change to \(target.kind) could not be verified."
        }
    }
}

@MainActor public final class DesktopTransactionStore {
    private struct Baseline: Codable {
        let target: DesktopTarget
        let original: Data?
        var managed: Data?
    }

    private struct Intent: Codable {
        let target: DesktopTarget
        let before: Data?
        let desired: Data?
        var attempted = false

        init(_ change: DesktopPlannedChange) {
            target = change.target
            before = change.before
            desired = change.desired
        }
    }

    private struct State: Codable {
        var version = 1
        var baselines: [Baseline] = []
        var journal: [Intent] = []
    }

    private let directory: URL
    private let location: URL
    private let lockDescriptor: Int32
    private let adapters: [String: any SurfaceAdapter]
    private var state: State

    public var outstandingTargets: [DesktopTarget] {
        state.baselines.map(\.target)
    }

    public var pendingRecoveryTargets: [DesktopTarget] {
        state.journal.filter(\.attempted).map(\.target)
    }

    public init(directory: URL, adapters: [String: any SurfaceAdapter]) throws {
        guard directory.isFileURL else { throw DesktopTransactionError.invalidStore }
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else {
            throw DesktopTransactionError.invalidStore
        }
        let lockURL = directory.appendingPathComponent("recovery.lock")
        let descriptor = lockURL.withUnsafeFileSystemRepresentation { path in
            open(path!, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        }
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        do {
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                if errno == EWOULDBLOCK { throw DesktopTransactionError.storeInUse }
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            let location = directory.appendingPathComponent("recovery.json")
            self.directory = directory
            self.location = location
            self.adapters = adapters
            var state = State()
            do {
                let values = try location.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink == false else {
                    throw DesktopTransactionError.invalidStore
                }
                state = try JSONDecoder().decode(State.self, from: Data(contentsOf: location))
                let baselineTargets = state.baselines.map(\.target)
                let journalTargets = state.journal.map(\.target)
                guard state.version == 1, Set(baselineTargets).count == baselineTargets.count,
                      Set(journalTargets).count == journalTargets.count else {
                    throw DesktopTransactionError.invalidStore
                }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // The first operation creates the recovery file.
            }
            self.state = state
            lockDescriptor = descriptor
        } catch {
            close(descriptor)
            throw error
        }
    }

    deinit {
        close(lockDescriptor)
    }

    public func plan(_ changes: [DesktopChange]) throws -> [DesktopPlannedChange] {
        guard state.journal.isEmpty else { throw DesktopTransactionError.pendingRecovery }
        var seen: Set<DesktopTarget> = []
        return try changes.compactMap { change in
            let target = change.target
            guard !target.kind.isEmpty, !target.identifier.isEmpty else {
                throw DesktopTransactionError.invalidTarget(target)
            }
            guard seen.insert(target).inserted else { throw DesktopTransactionError.duplicateTarget(target) }
            let adapter = try adapter(for: target)
            let before = try adapter.capture(target)
            if let baseline = state.baselines.first(where: { $0.target == target }),
               !adapter.matches(before, expected: baseline.managed, for: target) {
                throw DesktopTransactionError.externalChange(target)
            }
            if case let .unchanged(expected) = change.precondition,
               !adapter.matches(before, expected: expected, for: target) {
                throw DesktopTransactionError.externalChange(target)
            }
            guard !adapter.matches(before, expected: change.desired, for: target) else { return nil }
            try adapter.validate(before, for: target)
            try adapter.validate(change.desired, for: target)
            return DesktopPlannedChange(target: target, before: before, desired: change.desired)
        }
    }

    public func apply(_ changes: [DesktopChange], reviewing preview: [DesktopPlannedChange]? = nil) throws -> [DesktopIssue] {
        let planned = try plan(changes)
        if let preview {
            guard preview.count == planned.count else { throw DesktopTransactionError.stalePreview }
            for (current, reviewed) in zip(planned, preview) {
                let adapter = try adapter(for: current.target)
                guard current.target == reviewed.target, current.desired == reviewed.desired,
                      adapter.matches(current.before, expected: reviewed.before, for: current.target) else {
                    throw DesktopTransactionError.stalePreview
                }
            }
        }
        return try run(planned, restoring: false)
    }

    public func recover() throws -> [DesktopIssue] {
        var issues: [DesktopIssue] = []
        for item in state.journal.reversed() {
            if item.attempted {
                do {
                    let adapter = try adapter(for: item.target)
                    let current = try adapter.capture(item.target)
                    if !adapter.matches(current, expected: item.before, for: item.target) {
                        guard adapter.matches(current, expected: item.desired, for: item.target) else {
                            throw DesktopTransactionError.externalChange(item.target)
                        }
                        try adapter.validate(item.before, for: item.target)
                        try adapter.write(item.before, to: item.target)
                        let observed = try adapter.capture(item.target)
                        guard adapter.matches(observed, expected: item.before, for: item.target) else {
                            throw DesktopTransactionError.unverifiedWrite(item.target)
                        }
                    }
                } catch {
                    issues.append(DesktopIssue(target: item.target, message: error.localizedDescription))
                    continue
                }
            }
            var remaining = state
            remaining.journal.removeAll { $0.target == item.target }
            try persist(remaining)
        }
        return issues
    }

    public func restoreOriginals() throws -> [DesktopIssue] {
        let pending = try recover()
        guard pending.isEmpty else { return pending }

        var issues: [DesktopIssue] = []
        for baseline in state.baselines.reversed() {
            let target = baseline.target
            let change: DesktopPlannedChange
            do {
                let adapter = try adapter(for: target)
                let current = try adapter.capture(target)
                if adapter.matches(current, expected: baseline.original, for: target) {
                    var restored = state
                    restored.baselines.removeAll { $0.target == target }
                    try persist(restored)
                    continue
                }
                guard adapter.matches(current, expected: baseline.managed, for: target) else {
                    throw DesktopTransactionError.externalChange(target)
                }
                try adapter.validate(current, for: target)
                try adapter.validate(baseline.original, for: target)
                change = DesktopPlannedChange(target: target, before: current, desired: baseline.original)
            } catch {
                issues.append(DesktopIssue(target: target, message: error.localizedDescription))
                continue
            }
            issues += try run([change], restoring: true)
            if !state.journal.isEmpty { break }
        }
        return issues
    }

    private func run(_ planned: [DesktopPlannedChange], restoring: Bool) throws -> [DesktopIssue] {
        guard !planned.isEmpty else { return [] }
        var pending = state
        pending.journal = planned.map(Intent.init)
        try persist(pending)

        var latest = state.baselines
        var currentTarget = planned[0].target
        do {
            for (index, change) in planned.enumerated() {
                currentTarget = change.target
                let adapter = try adapter(for: currentTarget)
                var step = state
                step.journal[index].attempted = true
                try persist(step)
                do {
                    let current = try adapter.capture(currentTarget)
                    guard adapter.matches(current, expected: change.before, for: currentTarget) else {
                        throw DesktopTransactionError.externalChange(currentTarget)
                    }
                } catch {
                    step.journal[index].attempted = false
                    try persist(step)
                    throw error
                }
                try adapter.write(change.desired, to: currentTarget)
                let observed = try adapter.capture(currentTarget)
                guard adapter.matches(observed, expected: change.desired, for: currentTarget) else {
                    throw DesktopTransactionError.unverifiedWrite(currentTarget)
                }
                if restoring {
                    latest.removeAll { $0.target == currentTarget }
                } else if let existing = latest.firstIndex(where: { $0.target == currentTarget }) {
                    latest[existing].managed = observed
                } else {
                    latest.append(Baseline(target: currentTarget, original: change.before, managed: observed))
                }
            }
            var committed = state
            committed.baselines = latest
            committed.journal = []
            try persist(committed)
            return []
        } catch {
            let failure = DesktopIssue(target: currentTarget, message: error.localizedDescription)
            return [failure] + (try recover())
        }
    }

    private func adapter(for target: DesktopTarget) throws -> any SurfaceAdapter {
        guard let adapter = adapters[target.kind] else { throw DesktopTransactionError.adapterUnavailable(target) }
        return adapter
    }

    // Flush the new file before replacing the old journal. If replacement succeeds,
    // the live state must advance too, even if the directory cannot be synced.
    private func persist(_ next: State) throws {
        let data = try JSONEncoder().encode(next)
        let temporary = directory.appendingPathComponent("recovery-\(UUID().uuidString).tmp")
        if !FileManager.default.createFile(
            atPath: temporary.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        ) {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let handle = try FileHandle(forWritingTo: temporary)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        let result = temporary.withUnsafeFileSystemRepresentation { from in
            location.withUnsafeFileSystemRepresentation { to in
                rename(from!, to!)
            }
        }
        guard result == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        state = next
        let directoryDescriptor = directory.withUnsafeFileSystemRepresentation { path in
            open(path!, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }
        if directoryDescriptor >= 0 {
            _ = fsync(directoryDescriptor)
            close(directoryDescriptor)
        }
    }
}
