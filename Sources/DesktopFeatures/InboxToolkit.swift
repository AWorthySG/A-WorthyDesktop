import AppKit
import SwiftUI

/// Keep references only. Shelf, scan results and history expire with the app.
/// Only explicitly pinned URLs and the chosen output folder survive a restart.
@MainActor
final class InboxToolkit: ObservableObject {
    @Published var shelf = InboxCollection()
    @Published private(set) var favourites = InboxCollection()
    @Published private(set) var duplicates = InboxDuplicates()
    @Published private(set) var checking = false
    @Published private(set) var chatFolder: URL?
    @Published private(set) var exports: [InboxFile] = []
    @Published private(set) var exportWarning = false
    @Published private(set) var loadingExports = false
    private var check: Task<InboxDuplicates, Never>?
    private var load: Task<[InboxFile]?, Never>?
    private var checkID = UUID()
    private var loadID = UUID()

    private let defaults: UserDefaults
    private static let pinsKey = "A-Worthy.Shitbox.pins"
    private static let folderKey = "A-Worthy.Shitbox.exports"
    var folders: [URL] { favourites.files.map(\.url).filter(\.hasDirectoryPath) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        chatFolder = defaults.url(forKey: Self.folderKey)
        let pins = defaults.stringArray(forKey: Self.pinsKey) ?? []
        favourites.add(pins.compactMap {
            guard let url = URL(string: $0), url.isFileURL, (url.host ?? "").isEmpty else { return nil }
            return InboxFile(url: url, date: .distantPast, source: .all, cloudOnly: true)
        })
    }

    func updatePins(_ files: [InboxFile], remove: Bool) {
        if remove { favourites.remove(files) } else { favourites.add(files) }
        savePins()
    }

    private func savePins() {
        defaults.set(favourites.files.map { $0.url.absoluteString }, forKey: Self.pinsKey)
    }

    func applied(_ change: InboxChange, undo: Bool) { applied([change], undo: undo) }

    func applied(_ changes: [InboxChange], undo: Bool) {
        guard undo || changes.contains(where: { $0.kind == .rename }) else { return }
        var staged = shelf, pinned = favourites
        for change in changes {
            let old = undo ? change.destination : change.source
            let new: URL? = change.kind == .copy ? nil : (undo ? change.source : change.destination)
            staged.replace(old, with: new)
            pinned.replace(old, with: new)
        }
        shelf = staged
        favourites = pinned
        savePins()
    }

    func pickPins() {
        let picker = NSOpenPanel()
        picker.title = "Pin files or folders"
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        picker.prompt = "Pin"
        guard picker.runModal() == .OK else { return }
        updatePins(picker.urls.map { InboxFile(url: $0, date: .distantPast, source: .all, cloudOnly: true) }, remove: false)
    }

    func pickChatFolder() {
        let picker = NSOpenPanel()
        picker.title = "Choose a folder for saved ChatGPT files"
        picker.message = "Outputs will include the files directly inside this folder. Choose a dedicated folder for your ChatGPT exports."
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.prompt = "Use folder"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        defaults.set(url, forKey: Self.folderKey)
        chatFolder = url
        refreshExports()
    }

    func clearChatFolder() {
        defaults.removeObject(forKey: Self.folderKey)
        chatFolder = nil
        refreshExports()
    }

    func refreshExports() {
        load?.cancel()
        let id = UUID()
        loadID = id
        exports = []
        exportWarning = false
        loadingExports = false
        guard let folder = chatFolder, !DesktopPrivacy.active else { return }
        loadingExports = true
        let task = Task.detached(priority: .utility) { () -> [InboxFile]? in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey,
                .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
            guard let directory = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]),
                  directory.isDirectory == true, directory.isPackage != true, directory.isSymbolicLink != true,
                  let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                          options: .skipsHiddenFiles) else { return nil }
            var results = [InboxFile]()
            for url in urls {
                if Task.isCancelled { return nil }
                guard let meta = try? url.resourceValues(forKeys: keys), meta.isRegularFile == true,
                      !InboxFile.partials.contains(url.pathExtension.lowercased()),
                      meta.isSymbolicLink != true, meta.isAliasFile != true else { continue }
                results.append(InboxFile(url: url, date: meta.contentModificationDate ?? .distantPast,
                    source: .documents, relativeFolder: "ChatGPT", cloudOnly: meta.ubiquitousItemDownloadingStatus == .notDownloaded))
            }
            return results
        }
        load = task
        Task { [weak self] in
            let result = await task.value
            guard let self, id == self.loadID else { return }
            self.exports = result ?? []
            self.exportWarning = result == nil
            self.loadingExports = false
            self.load = nil
        }
    }

    func stop() {
        load?.cancel()
        loadID = UUID()
        load = nil
        loadingExports = false
        exports = []
        resetCheck()
    }

    func resetCheck() {
        check?.cancel()
        checkID = UUID()
        check = nil
        checking = false
        duplicates = InboxDuplicates()
    }

    func findDuplicates(in files: [InboxFile]) {
        resetCheck()
        guard !DesktopPrivacy.active else { return }
        checking = true
        let id = checkID
        let items = files.filter { $0.source == .downloads || $0.source == .telegram }
        let task = Task.detached(priority: .utility) { InboxDuplicates.find(in: items) }
        check = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.checkID == id else { return }
            self.duplicates = result
            self.checking = false
            self.check = nil
        }
    }
}

/// A copy-only drop destination so a Finder drag cannot move the original.
struct ShelfDropZone: NSViewRepresentable {
    let receive: ([URL]) -> Void
    let open: () -> Void

    func makeNSView(context: Context) -> Target {
        let target = Target()
        target.registerForDraggedTypes([.fileURL])
        return target
    }

    func updateNSView(_ target: Target, context: Context) {
        target.receive = receive
        target.open = open
    }

    final class Target: NSView {
        var receive: (([URL]) -> Void)?
        var open: (() -> Void)?
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { open?() }
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard !DesktopPrivacy.active, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
            return .copy
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard !DesktopPrivacy.active, sender.draggingSourceOperationMask.contains(.copy),
                  let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                    options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty else { return false }
            receive?(files)
            return true
        }
    }
}
