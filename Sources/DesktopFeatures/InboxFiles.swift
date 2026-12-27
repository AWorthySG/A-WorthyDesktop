import Darwin
import DesktopCore
import Foundation
import UniformTypeIdentifiers

/// A view of the originals. No staged copies, background folder watchers or persistent file index.
struct InboxFile: Identifiable, Hashable, Sendable {
    enum Filter: String, CaseIterable {
        case all = "All", downloads = "Downloads", telegram = "Telegram"
        case claudeOutputs = "Claude Outputs"
        case screenshots = "Screenshots", photos = "Photos", pdf = "PDFs", documents = "Documents"
    }

    let url: URL
    let date: Date
    let source: Filter
    var relativeFolder = ""
    var cloudOnly = false
    var id: URL { url }
    var name: String { url.lastPathComponent }
    static let documentTypes = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages",
                                "numbers", "key", "rtf", "txt", "odt", "csv", "md"]
    static let partials = ["crdownload", "part", "download", "tmp", "partial"]
    private static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff", "avif",
        "raw", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"
    ]

    var isPhoto: Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        return Self.photoExtensions.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .image) == true
    }

    func matches(_ filter: Filter, search: String) -> Bool {
        let ext = url.pathExtension.lowercased()
        let include = filter == .all || filter == source
            || (filter == .photos && isPhoto)
            || (filter == .pdf && ext == "pdf")
            || (filter == .documents && Self.documentTypes.contains(ext))
        guard include else { return false }
        return search.split(whereSeparator: \.isWhitespace).allSatisfy {
            name.localizedStandardContains(String($0))
                || (filter == .claudeOutputs && relativeFolder.localizedStandardContains(String($0)))
        }
    }

    /// Direct sources take precedence over a second result from Spotlight.
    static func merge(local: [Self], indexed: [Self]) -> [Self] {
        var seen = Set<String>()
        return (local + indexed).filter { seen.insert($0.url.standardizedFileURL.path).inserted }
            .sorted { $0.date == $1.date ? $0.url.path < $1.url.path : $0.date > $1.date }
    }

    struct Scan: Sendable {
        var files: [InboxFile] = []
        var unavailable: [String] = []
        var subjects: [ClaudeOutputGroups.Subject] = []
    }

    static let claudeOutputsFolder = URL.homeDirectory.appending(
        path: "Library/Mobile Documents/com~apple~CloudDocs/A-Worthy Claude Outputs", directoryHint: .isDirectory)

    /// Walk only the selected tree's metadata. Never descend into aliases, linked
    /// directories, packages or photo libraries, or ask iCloud to download a file.
    static func scanClaudeOutputs(at root: URL) -> Scan {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
            .isPackageKey, .isAliasFileKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
        var result = Scan()
        var pending = [(root, "")]
        while let (folder, relative) = pending.popLast() {
            guard !Task.isCancelled else { return Scan() }
            do {
                let directory = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
                guard directory.isDirectory == true, directory.isSymbolicLink != true, directory.isPackage != true,
                      folder.pathExtension.lowercased() != "photoslibrary" else {
                    if relative.isEmpty { result.unavailable.append(root.lastPathComponent) }
                    continue
                }
                let children = try FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
                for url in children {
                    guard !Task.isCancelled else { return Scan() }
                    guard !partials.contains(url.pathExtension.lowercased()),
                          let values = try? url.resourceValues(forKeys: keys),
                          values.isSymbolicLink != true, values.isAliasFile != true, values.isPackage != true else { continue }
                    if values.isDirectory == true {
                        pending.append((url, relative.isEmpty ? url.lastPathComponent : relative + " / " + url.lastPathComponent))
                    } else if values.isRegularFile == true {
                        result.files.append(Self(url: url, date: values.contentModificationDate ?? .distantPast,
                                                 source: .claudeOutputs, relativeFolder: relative,
                                                 cloudOnly: values.ubiquitousItemDownloadingStatus == .notDownloaded))
                    }
                }
            } catch {
                result.unavailable.append(folder.lastPathComponent)
            }
        }
        result.files.sort { $0.date == $1.date ? $0.url.path < $1.url.path : $0.date > $1.date }
        // Group once on the scan worker. Keep the flat recent list for the other tabs.
        result.subjects = ClaudeOutputGroups.build(result.files)
        return result
    }

    static func scan(downloads: URL, screenshots: URL, desktop: URL, pictures: URL? = nil, limit: Int = 100) -> Scan {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
                                         .addedToDirectoryDateKey, .isDirectoryKey, .creationDateKey]
        var result = Scan()
        func contents(_ root: URL) -> [URL] {
            guard !Task.isCancelled,
                  !root.pathComponents.contains(where: { $0.lowercased().hasSuffix(".photoslibrary") }) else { return [] }
            do {
                let directory = try root.resourceValues(forKeys: [.isSymbolicLinkKey, .isPackageKey])
                guard directory.isSymbolicLink != true, directory.isPackage != true else { return [] }
                return try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys),
                                                       options: .skipsHiddenFiles)
            } catch {
                result.unavailable.append(root.lastPathComponent)
                return []
            }
        }
        func append(_ files: [URL], source: Filter) {
            let items = files.compactMap { url -> InboxFile? in
                guard !Task.isCancelled, !partials.contains(url.pathExtension.lowercased()),
                      let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                if source == .screenshots {
                    let marked = getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
                    guard ScreenCaptures.isCapture(name: url.lastPathComponent, flagged: marked) else { return nil }
                }
                let date = values.addedToDirectoryDate ?? values.creationDate ?? values.contentModificationDate
                let item = Self(url: url, date: date ?? .distantPast, source: source)
                return source == .photos && !item.isPhoto ? nil : item
            }
            result.files += items.sorted { $0.date > $1.date }.prefix(max(0, limit))
        }

        let captures = contents(screenshots)
        let months = captures.filter {
            $0.lastPathComponent.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil
                && (try? $0.resourceValues(forKeys: keys))?.isDirectory == true
                && (try? $0.resourceValues(forKeys: keys))?.isSymbolicLink != true
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(3)
        let capturesOnDesktop = screenshots.standardizedFileURL.path == desktop.standardizedFileURL.path
        let extra = capturesOnDesktop ? [] : contents(desktop)
        append(captures + months.flatMap(contents) + extra, source: .screenshots)
        let telegram = downloads.appending(path: "Telegram Desktop", directoryHint: .isDirectory)
        if manager.fileExists(atPath: telegram.path) { append(contents(telegram), source: .telegram) }
        append(contents(downloads), source: .downloads)

        // Photos also matches images already in other categories. Keep those source
        // labels and reserve this batch for additional files, never a library's contents.
        let desktopImages = capturesOnDesktop ? captures : extra
        var seen = Set(result.files.map { $0.url.standardizedFileURL.path })
        let candidates = desktopImages + (pictures.map(contents) ?? [])
        append(candidates.filter { seen.insert($0.standardizedFileURL.path).inserted }, source: .photos)
        return result
    }
}

/// Changes are explicit, restricted to regular files and never replace an existing destination.
/// Undo is conservatively refused if a file was edited or replaced after the operation.
struct InboxChange: Sendable {
    enum Kind: String, Sendable { case rename = "Rename", copy = "Copy" }
    enum Failure: LocalizedError {
        case invalidName, notRegular, changed, collision, sameFolder
        var errorDescription: String? {
            switch self {
            case .invalidName: "Enter a name without a leading dot, slash, colon or line break."
            case .notRegular: "Select an available file. Folders and aliases cannot be organised here."
            case .changed: "A file changed since this action. Check both locations in Finder."
            case .collision: "That name is already taken. Choose another name or folder."
            case .sameFolder: "The file is already in this folder."
            }
        }
    }

    struct Stamp: Equatable, Sendable {
        let volume: UInt64
        let inode: UInt64
        let date: Date
        let size: UInt64
        init(_ url: URL) throws {
            guard url.isFileURL else { throw Failure.notRegular }
            let info = try FileManager.default.attributesOfItem(atPath: url.path)
            guard info[.type] as? FileAttributeType == .typeRegular,
                  let volume = info[.systemNumber] as? NSNumber,
                  let inode = info[.systemFileNumber] as? NSNumber,
                  let date = info[.modificationDate] as? Date,
                  let size = info[.size] as? NSNumber else { throw Failure.notRegular }
            self.volume = volume.uint64Value
            self.inode = inode.uint64Value
            self.date = date
            self.size = size.uint64Value
        }
    }

    let id = UUID()
    let kind: Kind
    let source: URL
    let destination: URL
    private let original: Stamp
    private let result: Stamp

    private static func renameExclusive(_ source: URL, to destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST { throw Failure.collision }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    static func renameTarget(_ file: URL, stem: String) throws -> URL {
        let name = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.invalidName }
        let ext = file.pathExtension
        let newName = ext.isEmpty ? name : name + "." + ext
        guard newName.utf8.count <= 255 else { throw CocoaError(.fileWriteInvalidFileName) }
        return file.deletingLastPathComponent().appendingPathComponent(newName, isDirectory: false)
    }

    static func rename(_ file: URL, stem: String) throws -> Self {
        let target = try renameTarget(file, stem: stem)
        let stamp = try Stamp(file)
        try renameExclusive(file, to: target)
        return Self(kind: .rename, source: file, destination: target, original: stamp, result: stamp)
    }

    static func copy(_ file: URL, to folder: URL) throws -> Self {
        let original = try Stamp(file)
        guard folder.isFileURL, try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        else { throw Failure.notRegular }
        let destination = folder.appendingPathComponent(file.lastPathComponent, isDirectory: false)
        guard file.standardizedFileURL.path != destination.standardizedFileURL.path else { throw Failure.sameFolder }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.collision }
        try FileManager.default.copyItem(at: file, to: destination)
        return try Self(kind: .copy, source: file, destination: destination, original: original, result: Stamp(destination))
    }

    func undo() throws {
        guard try Stamp(destination) == result else { throw Failure.changed }
        switch kind {
        case .rename:
            try Self.renameExclusive(destination, to: source)
        case .copy:
            guard try Stamp(source) == original,
                  FileManager.default.contentsEqual(atPath: source.path, andPath: destination.path),
                  try Stamp(destination) == result, try Stamp(source) == original else { throw Failure.changed }
            try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
        }
    }
}
