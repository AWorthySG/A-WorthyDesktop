import Darwin
import Foundation

/// Every batch has a read-only preview. All destinations are checked before
/// writing, then each item is checked again immediately before changing it.
struct InboxBatch: Sendable {
    enum Action: Sendable, Equatable {
        case copy(URL)
        case prefix(String)
        case suffix(String)
        case number(String)

        var kind: InboxChange.Kind {
            if case .copy = self { return .copy }
            return .rename
        }

        func target(for url: URL, index: Int) throws -> URL {
            let stem = url.deletingPathExtension().lastPathComponent
            switch self {
            case .copy(let folder):
                return folder.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            case .prefix(let prefix):
                return try InboxChange.renameTarget(url, stem: prefix + stem)
            case .suffix(let suffix):
                return try InboxChange.renameTarget(url, stem: stem + suffix)
            case .number(let title):
                return try InboxChange.renameTarget(url, stem: title + String(format: " %02d", index + 1))
            }
        }
    }

    struct Entry: Identifiable, Sendable {
        let source: URL
        let destination: URL
        let stamp: InboxChange.Stamp
        let folderID: Directory
        var id: URL { source }

        func validate() throws {
            guard try InboxChange.Stamp(source) == stamp,
                  try Directory(destination.deletingLastPathComponent()) == folderID else {
                throw InboxChange.Failure.changed
            }
            var target = stat()
            guard lstat(destination.path, &target) == -1, errno == ENOENT else { throw InboxChange.Failure.collision }
        }
    }

    struct Directory: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ folder: URL) throws {
            var info = stat()
            guard folder.isFileURL, (folder.host ?? "").isEmpty,
                  lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  try folder.resourceValues(forKeys: [.isPackageKey]).isPackage != true else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    struct Outcome: Sendable {
        var completed: [InboxChange] = []
        var issue: String?

        static func undo(_ changes: [InboxChange]) -> Self {
            var result = Self()
            for change in changes.reversed() {
                do {
                    try change.undo()
                    result.completed.append(change)
                } catch {
                    result.issue = change.destination.lastPathComponent + " · " + error.localizedDescription
                    break
                }
            }
            return result
        }
    }

    struct Issue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let action: Action
    let entries: [Entry]

    init(_ files: [InboxFile], action: Action) throws {
        guard files.count > 1 else { throw InboxChange.Failure.notRegular }
        var prepared: [Entry] = []
        var sources = Set<String>(), targets = Set<String>()
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            do {
                let url = file.url
                guard url.isFileURL, (url.host ?? "").isEmpty, !url.hasDirectoryPath,
                      sources.insert(url.standardizedFileURL.path).inserted else { throw InboxChange.Failure.notRegular }
                var info = stat()
                guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                      info.st_flags & UInt32(SF_DATALESS) == 0,
                      let meta = try? url.resourceValues(forKeys: [.isAliasFileKey, .ubiquitousItemDownloadingStatusKey]),
                      meta.isAliasFile != true, meta.ubiquitousItemDownloadingStatus != .notDownloaded else {
                    throw Issue(message: "Select regular files downloaded to this Mac.")
                }
                let target = try action.target(for: url, index: index)
                let folder = try Directory(target.deletingLastPathComponent())
                guard url.standardizedFileURL.path != target.standardizedFileURL.path else {
                    throw action.kind == .copy ? InboxChange.Failure.sameFolder : InboxChange.Failure.invalidName
                }
                let key = "\(folder.device)/\(folder.inode)/" + target.lastPathComponent.lowercased()
                guard targets.insert(key).inserted else { throw InboxChange.Failure.collision }
                let item = Entry(source: url, destination: target, stamp: try InboxChange.Stamp(url), folderID: folder)
                try item.validate()
                prepared.append(item)
            } catch {
                throw Issue(message: file.name + " · " + error.localizedDescription)
            }
        }
        self.action = action
        entries = prepared
    }

    func apply() -> Outcome {
        var result = Outcome()
        do {
            for entry in entries { try entry.validate() }
            for entry in entries {
                try entry.validate()
                let change: InboxChange
                switch action {
                case .copy(let folder): change = try InboxChange.copy(entry.source, to: folder)
                default:
                    let target = entry.destination
                    let stem = entry.source.pathExtension.isEmpty ? target.lastPathComponent :
                        target.deletingPathExtension().lastPathComponent
                    change = try InboxChange.rename(entry.source, stem: stem)
                }
                result.completed.append(change)
            }
        } catch { result.issue = error.localizedDescription }
        return result
    }
}

/// Keep a batch together as one undo action and retain the unprocessed tail
/// if an edited file prevents the entire batch from being undone.
struct InboxHistoryItem: Identifiable, Sendable {
    let id = UUID()
    var changes: [InboxChange]
    var kind: InboxChange.Kind { changes[0].kind }
    var title: String {
        kind.rawValue + " · " + (changes.count > 1 ? "\(changes.count) files" : changes[0].destination.lastPathComponent)
    }
}
