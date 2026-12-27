import AppKit
import DesktopCore
import SwiftUI

enum InboxLayout {
    static let minimumSize = NSSize(width: 810, height: 510)

    // A full portrait page in Quick Look scales with the available height.
    static func initialSize(available: NSSize) -> NSSize {
        NSSize(width: max(minimumSize.width, min(960, available.width)),
               height: max(minimumSize.height, min(680, available.height - TopBarLayout.height - 16)))
    }

    static func listWidth(in width: CGFloat, fraction: Double = 0.44) -> CGFloat {
        let initial = max(360, (width * 0.44).rounded(.down))
        let desired = fraction == 0.44 || !fraction.isFinite ? initial : width * fraction
        return max(0, min(width - 406, max(260, desired)))
    }
}

@MainActor
final class InboxPresentation: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var files: [InboxFile] = []
    @Published private(set) var claudeOutputs = InboxFile.Scan()
    @Published private(set) var scanningClaude = false
    @Published private(set) var scanning = false
    @Published private(set) var working = false
    @Published private(set) var unavailable = ""
    @Published private(set) var notice = ""
    let tools = InboxToolkit()
    @Published private(set) var history: [InboxHistoryItem] = []
    private var pendingCommand: InboxCommand?
    var lastChange: InboxHistoryItem? { history.last }
    func prepare(_ command: InboxCommand) { pendingCommand = command }
    private var requestedDuplicates = false
    private(set) var student: URL?
    private(set) var materials: URL?
    private var window: NSWindow?
    private let index = InboxIndex()
    private var scan: Task<InboxFile.Scan, Never>?
    private var claudeScan: Task<InboxFile.Scan, Never>?
    private var generation = UUID()
    private var local: [InboxFile] = []
    private var documents: [InboxFile] = []

    func show(student: URL?, materials: URL?, palette: DesktopFeaturesPalette, filter: InboxFile.Filter = .all) {
        let command = pendingCommand
        pendingCommand = nil
        if working { window?.makeKeyAndOrderFront(nil); return }
        requestedDuplicates = command == .duplicates && !DesktopPrivacy.active
        self.student = student
        self.materials = materials
        notice = ""
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 960, height: 800)
        let available = NSWindow.contentRect(forFrameRect: visible, styleMask: style).size
        let panel = window ?? NSWindow(contentRect: .init(origin: .zero, size: InboxLayout.initialSize(available: available)),
                                       styleMask: style, backing: .buffered, defer: true)
        panel.title = "A-Worthy Shitbox"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.delegate = self
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: InboxView(model: self, palette: palette, filter: filter, command: command))
        panel.contentMinSize = InboxLayout.minimumSize
        if window == nil {
            panel.center()
            // Keep the title bar clear of the launcher on shorter displays.
            let top = max(visible.minY + panel.frame.height, visible.maxY - TopBarLayout.height - 8)
            if panel.frame.maxY > top {
                panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
            }
        }
        window = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        refresh()
    }

    func hide() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        tools.stop()
        requestedDuplicates = false
        generation = UUID()
        scan?.cancel()
        scan = nil
        claudeScan?.cancel()
        claudeScan = nil
        claudeOutputs = InboxFile.Scan()
        scanningClaude = false
        scanning = false
        index.stop()
        window = nil
        local = []
        documents = []
        files = []
    }

    func clearNotice() { notice = "" }

    private func updateFiles() {
        // Match the existing recent-file limit in the combined view. The dedicated
        // Claude tab searches the entire tree, including older lesson materials.
        files = InboxFile.merge(local: local + claudeOutputs.files.prefix(100), indexed: documents)
    }

    func stopExtras() {
        requestedDuplicates = false
        tools.stop()
    }

    func cancelDuplicates() {
        requestedDuplicates = false
        tools.resetCheck()
    }

    func findDuplicates() {
        if scanning { requestedDuplicates = true }
        else { tools.findDuplicates(in: local) }
    }

    func collect(_ urls: [URL]) { collect(urls, allowClosed: false) }
    func collectFromDock(_ urls: [URL]) { collect(urls, allowClosed: true) }

    private func collect(_ urls: [URL], allowClosed: Bool) {
        guard !DesktopPrivacy.active, !urls.isEmpty else { return }
        Task {
            let additions = await Task.detached(priority: .userInitiated) {
                urls.compactMap { url -> InboxFile? in
                    guard url.isFileURL, (url.host ?? "").isEmpty, !InboxFile.partials.contains(url.pathExtension.lowercased()),
                          let meta = try? url.resourceValues(forKeys: [.isRegularFileKey, .isAliasFileKey, .isSymbolicLinkKey,
                                                                      .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]),
                          meta.isRegularFile == true, meta.isAliasFile != true, meta.isSymbolicLink != true else { return nil }
                    return InboxFile(url: url, date: meta.contentModificationDate ?? .distantPast, source: .all,
                        relativeFolder: url.deletingLastPathComponent().lastPathComponent,
                        cloudOnly: meta.ubiquitousItemDownloadingStatus == .notDownloaded)
                }
            }.value
            guard !DesktopPrivacy.active, allowClosed || window != nil else { return }
            tools.shelf.add(additions)
            notice = additions.count < urls.count ? "Only available regular files can be added to the shelf." : "Added to shelf."
        }
    }

    func refresh() {
        tools.resetCheck()
        if tools.chatFolder != nil { tools.refreshExports() }
        scan?.cancel()
        let token = UUID()
        generation = token
        scanning = true
        unavailable = ""
        // A delayed iCloud provider must not hold up Downloads, or vice versa.
        claudeScan?.cancel()
        scanningClaude = true
        let cloud = Task.detached(priority: .utility) {
            InboxFile.scanClaudeOutputs(at: InboxFile.claudeOutputsFolder)
        }
        claudeScan = cloud
        Task { [weak self] in
            let result = await cloud.value
            guard let self, self.generation == token else { return }
            self.claudeOutputs = result
            self.updateFiles()
            self.scanningClaude = false
            self.claudeScan = nil
        }
        let captures = ScreenshotStack.folder
        let task = Task.detached(priority: .userInitiated) {
            InboxFile.scan(downloads: .downloadsDirectory, screenshots: captures, desktop: .desktopDirectory,
                           pictures: .picturesDirectory)
        }
        scan = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.generation == token else { return }
            self.local = result.files
            self.updateFiles()
            self.unavailable = result.unavailable.joined(separator: ", ")
            self.scanning = false
            self.scan = nil
            if self.requestedDuplicates {
                self.requestedDuplicates = false
                self.findDuplicates()
            }
        }
        index.refresh { [weak self] hits in
            guard let self, self.generation == token else { return }
            self.documents = hits
            self.updateFiles()
        }
    }

    func openClaudeOutputs() {
        if !NSWorkspace.shared.open(InboxFile.claudeOutputsFolder) {
            notice = "Check that A-Worthy Claude Outputs is available in iCloud Drive, then press ⌘R."
        }
    }

    func dragUnavailable() {
        notice = "A file is no longer available. Refresh Shitbox and try again."
    }

    func open(_ file: InboxFile) {
        if !NSWorkspace.shared.open(file.url) { notice = "Couldn’t open this file. Try showing it in Finder." }
    }

    func copy(_ file: InboxFile, whiteboard: Bool = false) {
        guard FileManager.default.isReadableFile(atPath: file.url.path) else {
            notice = "This file is unavailable. Refresh or check access in Finder."
            return
        }
        // Reading a cloud placeholder as an image can block the main thread.
        FolderStackPopup.copy(file.url, includeImage: !file.cloudOnly)
        notice = "Copied \(file.name)"
        if whiteboard, let app = QuickApps.installed.first(where: { $0.name == "Whiteboard" }) {
            notice = "Copied. Paste into Whiteboard with ⌘V."
            QuickApps.open(app)
        }
    }

    func chooseFolder(for file: InboxFile) {
        let picker = NSOpenPanel()
        picker.title = "Copy " + file.name
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.prompt = "Copy here"
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        fileCopy(file, to: folder)
    }

    func confirmFiling(_ file: InboxFile, to folder: URL) {
        guard !DesktopPrivacy.active else { return }
        let prompt = NSAlert()
        prompt.messageText = "Copy “" + file.name + "” to this folder?"
        prompt.informativeText = folder.path + "\nThe original stays in place. Existing files are never overwritten."
        prompt.addButton(withTitle: "Copy")
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn, !DesktopPrivacy.active else { return }
        fileCopy(file, to: folder)
    }

    func fileCopy(_ file: InboxFile, to folder: URL) {
        change { try InboxChange.copy(file.url, to: folder) }
    }

    func rename(_ file: InboxFile) {
        let prompt = NSAlert()
        prompt.messageText = "Rename this file?"
        prompt.informativeText = file.name + "\nThe file stays in its folder and keeps its extension."
        let field = NSTextField(string: file.url.deletingPathExtension().lastPathComponent)
        field.frame = .init(x: 0, y: 0, width: 330, height: 26)
        prompt.accessoryView = field
        prompt.window.initialFirstResponder = field
        prompt.addButton(withTitle: "Rename")
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue
        change { try InboxChange.rename(file.url, stem: name) }
    }

    func undo() {
        guard let lastChange else { return }
        undo(lastChange)
    }

    func undo(_ item: InboxHistoryItem) {
        guard !working, !DesktopPrivacy.active, let first = item.changes.first else { return }
        let prompt = NSAlert()
        let renaming = item.kind == .rename
        let count = item.changes.count
        prompt.messageText = renaming
            ? (count == 1 ? "Restore the previous name?" : "Restore \(count) previous names?")
            : (count == 1 ? "Move the copy to the Bin?" : "Move \(count) copies to the Bin?")
        let examples = item.changes.prefix(4).map { change in
            let path = (change.destination.path as NSString).abbreviatingWithTildeInPath
            return renaming ? path + " → " + change.source.lastPathComponent : path
        }
        prompt.informativeText = examples.joined(separator: "\n")
            + (count > 4 ? "\n… and \(count - 4) more" : "")
            + (renaming ? "" : "\nYour originals stay in their folders.")
        prompt.addButton(withTitle: "Undo " + first.kind.rawValue)
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        perform(undoing: item) { InboxBatch.Outcome.undo(item.changes) }
    }

    func apply(_ batch: InboxBatch) { perform { batch.apply() } }

    private func change(_ operation: @escaping @Sendable () throws -> InboxChange) {
        perform {
            do { return InboxBatch.Outcome(completed: [try operation()]) }
            catch { return InboxBatch.Outcome(issue: error.localizedDescription) }
        }
    }

    private func perform(undoing: InboxHistoryItem? = nil,
                         _ operation: @escaping @Sendable () -> InboxBatch.Outcome) {
        guard !working, !DesktopPrivacy.active else { return }
        working = true
        notice = "Working…"
        Task {
            defer { working = false }
            let result = await Task.detached(priority: .userInitiated, operation: operation).value
            let changes = result.completed
            if let first = changes.first {
                if let undoing {
                    let completed = Set(changes.map(\.id))
                    if let index = history.firstIndex(where: { $0.id == undoing.id }) {
                        var remaining = history[index]
                        remaining.changes.removeAll { completed.contains($0.id) }
                        if remaining.changes.isEmpty { history.remove(at: index) }
                        else { history[index] = remaining }
                    }
                    notice = changes.count > 1 ? "Undid changes to \(changes.count) files." : "Change undone."
                } else {
                    history.append(InboxHistoryItem(changes: changes))
                    if history.count > 30 { history.removeFirst() }
                    if changes.count > 1 {
                        notice = (first.kind == .copy ? "Copied" : "Renamed") + " \(changes.count) files."
                    } else {
                        notice = first.kind == .rename ? "Renamed to \(first.destination.lastPathComponent)"
                            : "Copied to \((first.destination.path as NSString).abbreviatingWithTildeInPath)"
                    }
                }
                tools.applied(changes, undo: undoing != nil)
                if window != nil { refresh() }
            }
            if let issue = result.issue {
                notice = changes.isEmpty ? issue : "Stopped after \(changes.count). " + issue
            }
        }
    }
}

@MainActor
private final class InboxViewState: ObservableObject {
    @Published var command: InboxCommand?
    @Published var query = ""
    @Published var filter: InboxFile.Filter
    @Published var selection: Set<URL> = []
    @Published private var browseGroups = InboxListing.Expansion()
    @Published private var searchGroups = InboxListing.Expansion(expandAll: true)

    var expansion: InboxListing.Expansion {
        get { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? browseGroups : searchGroups }
        set {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { browseGroups = newValue }
            else { searchGroups = newValue }
        }
    }

    func resetSearchGroups() { searchGroups = .init(expandAll: true) }

    init(filter: InboxFile.Filter, command: InboxCommand?) {
        self.filter = filter
        self.command = command
        self.query = command?.terms ?? ""
    }
}

/// Let each label use its own width so both end tabs remain visible at 810 pt.
private struct InboxTabs: NSViewRepresentable {
    @Binding var filter: InboxFile.Filter
    let custom: Bool

    func makeCoordinator() -> Coordinator { Coordinator($filter) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let tabs = NSSegmentedControl(labels: InboxFile.Filter.allCases.map(\.rawValue), trackingMode: .selectOne,
                                      target: context.coordinator, action: #selector(Coordinator.choose(_:)))
        tabs.controlSize = .large
        tabs.segmentDistribution = .fillProportionally
        tabs.font = TopBarTypography.native(14, weight: 800)
        tabs.setAccessibilityLabel("Source or type")
        tabs.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tabs.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return tabs
    }

    func updateNSView(_ tabs: NSSegmentedControl, context: Context) {
        tabs.selectedSegment = custom ? -1 : InboxFile.Filter.allCases.firstIndex(of: filter) ?? 0
    }

    @MainActor final class Coordinator: NSObject {
        let filter: Binding<InboxFile.Filter>
        init(_ filter: Binding<InboxFile.Filter>) { self.filter = filter }

        @objc func choose(_ tabs: NSSegmentedControl) {
            let filters = InboxFile.Filter.allCases
            guard filters.indices.contains(tabs.selectedSegment) else { return }
            filter.wrappedValue = filters[tabs.selectedSegment]
        }
    }
}

private struct InboxView: View {
    @ObservedObject var model: InboxPresentation
    @ObservedObject var tools: InboxToolkit
    @State private var hidden = DesktopPrivacy.active
    @State private var batch: InboxBatchView.Request?
    @AppStorage("A-Worthy.Shitbox.versions") private var versions = false
    @State private var splitStart: CGFloat?
    @State private var resizing: Double?
    @AppStorage("A-Worthy.Shitbox.listFraction") private var split = 0.44
    let palette: DesktopFeaturesPalette
    @StateObject private var state: InboxViewState
    @FocusState private var searching: Bool

    init(model: InboxPresentation, palette: DesktopFeaturesPalette, filter: InboxFile.Filter, command: InboxCommand?) {
        self.tools = model.tools
        self.model = model
        self.palette = palette
        _state = StateObject(wrappedValue: InboxViewState(filter: filter, command: command))
    }

    private var isClaude: Bool { state.command == nil && state.filter == .claudeOutputs }
    private var canGroup: Bool { state.command == nil && ![.photos, .screenshots].contains(state.filter) }
    private var grouping: Bool { versions && canGroup }
    private var isPhotos: Bool { state.command == nil && state.filter == .photos }
    private var scanning: Bool {
        switch state.command {
        case .duplicates: model.scanning || tools.checking
        case .outputs, .recent: model.scanningClaude || model.scanning || tools.loadingExports
        default: isClaude ? model.scanningClaude : model.scanning
        }
    }
    private var unavailable: String {
        isClaude ? model.claudeOutputs.unavailable.joined(separator: ", ") : model.unavailable
    }

    var body: some View {
        Group {
            if hidden {
                ContentUnavailableView("Classroom privacy", systemImage: "eye.slash",
                    description: Text("File names and previews are hidden until privacy mode ends."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { content }
        }
        .onReceive(NotificationCenter.default.publisher(for: .desktopPrivacyChanged)) { _ in
            hidden = DesktopPrivacy.active
            if hidden { batch = nil; model.stopExtras() }
            else { tools.refreshExports() }
        }
    }

    private var listing: InboxListing {
        guard let command = state.command else {
            if grouping {
                return InboxListing(versions: isClaude ? model.claudeOutputs.files : model.files, filter: state.filter,
                                    search: state.query, expansion: state.expansion)
            }
            return isClaude
                ? InboxListing(subjects: model.claudeOutputs.subjects, search: state.query, expansion: state.expansion)
                : InboxListing(files: model.files.filter { $0.matches(state.filter, search: state.query) })
        }
        switch command {
        case .duplicates:
            return InboxListing(duplicates: tools.duplicates.groups, search: state.query)
        case .shelf, .favourites:
            let collection = command == .shelf ? tools.shelf : tools.favourites
            let live = Dictionary(model.files.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
            return InboxListing(files: collection.files.map { live[$0.url.path] ?? $0 }
                .filter { $0.matches(.all, search: state.query) })
        case .recent, .outputs:
            let available = InboxFile.merge(local: model.claudeOutputs.files + tools.exports, indexed: model.files)
            return InboxListing(files: command.recent(available, search: state.query))
        }
    }

    @ViewBuilder private var content: some View {
        let listing = self.listing
        let visible = listing.rows.compactMap(\.file)
        let selected = visible.filter { state.selection.contains($0.url) }
        VStack(spacing: 0) {
            header(listing, selected: selected)
            Divider()
            GeometryReader { area in
                HStack(spacing: 0) {
                    results(listing)
                        .frame(width: InboxLayout.listWidth(in: area.size.width, fraction: resizing ?? split))
                        .frame(maxHeight: .infinity)
                    resizeHandle(width: area.size.width)
                    detail(selected)
                        .frame(minWidth: 395, maxWidth: .infinity, maxHeight: .infinity)
                        .background(palette.focus.opacity(0.035))
                }
            }
            Divider()
            footer(count: listing.fileCount, subjects: listing.subjectCount)
        }
        .font(TopBarTypography.font(15, weight: 750))
        .background(Color(nsColor: palette.surface))
        .tint(palette.focus)
        .colorScheme(palette.dark ? .dark : .light)
        .sheet(item: $batch) { request in
            InboxBatchView(request: request, submit: model.apply)
                .tint(palette.focus)
        }
        .onAppear { searching = true }
        .onChange(of: state.query) { _, _ in state.resetSearchGroups() }
        .onChange(of: visible.map(\.url)) { _, visible in
            state.selection.formIntersection(visible)
        }
        .onExitCommand { model.hide() }
    }

    private func header(_ listing: InboxListing, selected: [InboxFile]) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(nsImage: DockStickers.shared["Shitbox"] ?? AWorthyIcon.image(.inbox, dark: palette.dark))
                    .resizable().scaledToFit().frame(width: 43, height: 43).accessibilityHidden(true)
                Text("A-Worthy Shitbox").font(TopBarTypography.font(24, weight: 950))
                Spacer()
                if canGroup {
                    Toggle(isOn: $versions) {
                        Label("Versions", systemImage: "doc.on.doc")
                    }.toggleStyle(.button)
                        .help("Group matching document names and show the newest edit first. Turn off to restore the usual view.")
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.focus)
                    TextField(isClaude ? "Search files and folders" : "Search file names", text: $state.query).textFieldStyle(.plain).focused($searching)
                    if !state.query.isEmpty {
                        Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).frame(minWidth: 160, idealWidth: 285, maxWidth: 310)
                .background(palette.focus.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                Button {
                    model.refresh()
                    if state.command == .duplicates { model.findDuplicates() }
                } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh files (⌘R)").accessibilityLabel("Refresh files")
                    .keyboardShortcut("r").disabled(scanning || model.working)
            }
            InboxTabs(filter: Binding(get: { state.filter }, set: { filter in
                if state.command != nil { setCommand(nil) }
                state.filter = filter
            }), custom: state.command != nil).frame(maxWidth: .infinity)
            toolRow(selected)
            if isClaude && !grouping {
                HStack(spacing: 8) {
                    Label("iCloud Drive", systemImage: "icloud").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    Text(InboxFile.claudeOutputsFolder.lastPathComponent)
                    Spacer()
                    Button(listing.hasOpenSubject ? "Collapse all" : "Expand all") {
                        state.expansion = .init(expandAll: !listing.hasOpenSubject)
                    }
                    .disabled(listing.subjectCount == 0)
                    Button(action: model.openClaudeOutputs) {
                        Label("Open in Finder", systemImage: "folder")
                    }
                    .disabled(scanning || (model.claudeOutputs.files.isEmpty && !unavailable.isEmpty))
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    @ViewBuilder
    private func results(_ listing: InboxListing) -> some View {
        if listing.rows.isEmpty {
            if scanning { ProgressView(tools.checking ? "Comparing downloaded files…" : "Collecting files…") }
            else if let command = state.command { emptyTool(command) }
            else if isClaude && model.claudeOutputs.files.isEmpty {
                if unavailable.isEmpty {
                    ContentUnavailableView("No Claude outputs yet", systemImage: "folder",
                        description: Text("Save a file in this folder or a subfolder, then press ⌘R."))
                } else {
                    ContentUnavailableView("Folder unavailable", systemImage: "icloud.slash",
                        description: Text("Check that A-Worthy Claude Outputs is available in iCloud Drive, then press ⌘R."))
                }
            }
            else if isPhotos && state.query.isEmpty {
                ContentUnavailableView("No photos yet", systemImage: "photo.on.rectangle",
                    description: Text("Save an image in Pictures or Downloads, then refresh with ⌘R."))
            } else {
                ContentUnavailableView("No matching files", systemImage: "tray",
                    description: Text(state.query.isEmpty ? "Try another category or refresh." : "Try a shorter file name."))
            }
        } else {
            InboxFileList(rows: listing.rows, selection: $state.selection, model: model, photos: isPhotos,
                          grouped: isClaude && !grouping, dark: palette.dark) { key in
                state.expansion.toggle(key)
            }
        }
    }

    private func dragHandle(_ files: [InboxFile]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.draw.fill")
            Text(files.count == 1 ? "Drag file" : "Drag \(files.count) files")
                .font(TopBarTypography.font(15, weight: 900)).fixedSize()
            if let item = files.first, files.count == 1 {
                Text(item.name).lineLimit(1).truncationMode(.middle)
            }
        }
        .foregroundStyle(palette.focus)
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity)
        .background(palette.focus.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay { InboxDragHandle(files: files, unavailable: model.dragUnavailable) }
        .help("Drag to a Finder folder or an app that accepts files.")
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func detail(_ selected: [InboxFile]) -> some View {
        if selected.contains(where: { $0.url.hasDirectoryPath }) {
            VStack(spacing: 14) {
                Image(systemName: "folder.fill").font(.system(size: 46)).foregroundStyle(palette.focus)
                Text(selected.count > 1 ? "Select a single folder to open it." : selected[0].name)
                if selected.count == 1 { Button("Open folder") { model.open(selected[0]) } }
            }
        } else if selected.count > 1 {
            VStack(spacing: 16) {
                Image(systemName: "doc.on.doc").font(.system(size: 42)).foregroundStyle(palette.focus)
                Text("\(selected.count) files selected").font(TopBarTypography.font(20, weight: 900))
                HStack {
                    Button("Copy to folder…") {
                        let panel = NSOpenPanel()
                        panel.title = "Select a folder for the copies"
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.prompt = "Preview copies"
                        guard panel.runModal() == .OK, let folder = panel.url, !DesktopPrivacy.active else { return }
                        batch = .init(files: selected, folder: folder)
                    }.buttonStyle(.borderedProminent)
                    Button("Rename files…") { batch = .init(files: selected, folder: nil) }
                }
                Text("Review the changes before confirming.").foregroundStyle(.secondary)
                dragHandle(selected)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(selected.map(\.url)) }
            }
            .padding(20).disabled(model.working)
        } else if let item = selected.first {
            VStack(spacing: 10) {
                if item.source == .all && item.date == .distantPast {
                    Text("Pinned file · Open to view").foregroundStyle(.secondary).frame(maxHeight: .infinity)
                } else if item.cloudOnly {
                    ContentUnavailableView("Stored in iCloud", systemImage: "icloud.and.arrow.down",
                        description: Text("Open the file to download it, then press ⌘R to preview it here."))
                } else {
                    QuickLookPreview(url: item.url).frame(maxWidth: .infinity, minHeight: 100, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                dragHandle(selected)
                HStack {
                    Button("Open") { model.open(item) }.buttonStyle(.borderedProminent)
                    Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    Button("Copy") { model.copy(item) }
                    Button("Rename…") { model.rename(item) }
                }
                HStack {
                    Menu {
                        if let target = suggestion(item) {
                            Button("Suggested · " + target.lastPathComponent + "…") { model.confirmFiling(item, to: target) }
                            Divider()
                        }
                        ForEach(tools.folders, id: \.self) { folder in
                            Button("★ " + folder.lastPathComponent + "…") { model.confirmFiling(item, to: folder) }
                        }
                        if let student = model.student {
                            Button("Student · \((student.path as NSString).abbreviatingWithTildeInPath)") { model.confirmFiling(item, to: student) }
                        }
                        if let materials = model.materials {
                            Button("Materials · \((materials.path as NSString).abbreviatingWithTildeInPath)") { model.confirmFiling(item, to: materials) }
                        }
                        Button("Choose Folder…") { model.chooseFolder(for: item) }
                    } label: { Label("Copy to folder", systemImage: "folder.badge.plus") }
                    if QuickApps.installed.contains(where: { $0.name == "Whiteboard" }) {
                        Button("Copy & Open Whiteboard") { model.copy(item, whiteboard: true) }
                            .help("Copy the file and switch to Whiteboard. Paste there with ⌘V if supported.")
                    }
                }
            }
            .disabled(model.working).padding(.horizontal, 16).padding(.vertical, 12)
        } else if state.command == .shelf && !tools.shelf.files.isEmpty {
            VStack(spacing: 12) {
                Text("Drag the entire shelf").font(TopBarTypography.font(18, weight: 900))
                dragHandle(tools.shelf.files)
                Button("Clear shelf", action: { tools.shelf = InboxCollection() })
                Text("The originals stay in place.").foregroundStyle(.secondary)
            }.padding()
        } else if isClaude && !grouping {
            ContentUnavailableView("Choose a subject, then a date", systemImage: "folder",
                description: Text("Select a file to preview or drag it. Search opens matching groups automatically."))
        } else {
            ContentUnavailableView(isPhotos ? "Choose a photo" : "Choose a file",
                systemImage: isPhotos ? "photo.on.rectangle" : "doc.text.magnifyingglass",
                description: Text("Drag to a folder or app. Use ⌘-click or Shift-click to select several files."))
        }
    }

    private func footer(count: Int, subjects: Int) -> some View {
        HStack(spacing: 12) {
            if model.working || scanning { ProgressView().controlSize(.small) }
            if model.notice.isEmpty {
                if let command = state.command {
                    Text(command.title + " · " + String(count)).foregroundStyle(palette.focus)
                    Text(toolSummary(command)).foregroundStyle(.secondary).lineLimit(2)
                } else if grouping {
                    Text("\(count) files · \(subjects) version groups").foregroundStyle(palette.focus)
                    Text("Latest edit first · Expand to see earlier versions").foregroundStyle(.secondary)
                } else if isPhotos {
                    Text(count == 1 ? "1 photo" : "\(count) photos").foregroundStyle(palette.focus)
                    Text("Pictures, Desktop, Downloads, Telegram, Claude Outputs and screenshots")
                        .foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(count == 1 ? "1 file" : "\(count) files").foregroundStyle(palette.focus)
                    let summary = subjects == 1 ? "1 subject" : "\(subjects) subjects"
                    Text(isClaude ? summary + " · Newest first" : "Latest 100 per source · Documents edited in the last 30 days")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(model.notice).lineLimit(2).help(model.notice)
            }
            Spacer()
            if !unavailable.isEmpty {
                Label("Unavailable", systemImage: "exclamationmark.triangle")
                    .help("Check Files and Folders access for " + unavailable)
            }
            if let latest = model.lastChange {
                Button("Undo " + latest.kind.rawValue, action: { model.undo() })
                    .disabled(model.working)
                    .help(latest.kind == .rename ? "Restore the previous name" : "Move only the unchanged copy to the Bin")
            }
        }
        .font(TopBarTypography.font(13, weight: 760))
        .padding(.horizontal, 18).frame(minHeight: 46)
    }
}

private extension InboxView {
    func suggestion(_ file: InboxFile) -> URL? {
        InboxFiling.suggestion(for: file, destinations: [model.student, model.materials].compactMap { $0 }
            + tools.folders + InboxFiling.subjectFolders(model.claudeOutputs.subjects))
    }

    func setCommand(_ next: InboxCommand?) {
        if state.command == .duplicates { model.cancelDuplicates() }
        model.clearNotice()
        state.selection = []
        state.query = next?.terms ?? ""
        state.command = next
        if next == .duplicates { model.findDuplicates() }
    }

    func toolButton(_ command: InboxCommand, name: String, icon: String) -> some View {
        let selected = state.command == command
        return Button { setCommand(selected ? nil : command) } label: {
            Label(name, systemImage: icon)
                .foregroundStyle(selected ? palette.focus : Color.primary)
                .padding(.horizontal, 7).padding(.vertical, 5)
                .background(palette.focus.opacity(selected ? 0.14 : 0.045), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func toolRow(_ selected: [InboxFile]) -> some View {
        HStack(spacing: 6) {
            toolButton(.shelf, name: "Shelf \(tools.shelf.files.count)", icon: "tray.full")
                .overlay {
                    ShelfDropZone(receive: model.collect) {
                        guard !model.working else { return }
                        setCommand(state.command == .shelf ? nil : .shelf)
                    }
                }
                .help("Drop files here to collect them, or click to see the shelf.")
            toolButton(.favourites, name: "Favourites", icon: "star")
            toolButton(.outputs(daysAgo: 0, claudeOnly: false, search: ""), name: "Today’s outputs", icon: "calendar")
            toolButton(.duplicates, name: "Duplicates", icon: "doc.on.doc")
                .help("Compare up to 100 files each from Downloads and Telegram. No files will be deleted.")
            Menu {
                Button("Pin files or folders…") { tools.pickPins() }
                Button("Choose ChatGPT outputs folder…") { tools.pickChatFolder() }
                if let folder = tools.chatFolder {
                    Button("Forget outputs folder · " + folder.lastPathComponent) { tools.clearChatFolder() }
                }
                Button("Reset preview width") { split = 0.44 }
                Divider()
                Button("Yesterday’s outputs") { setCommand(.outputs(daysAgo: 1, claudeOnly: false, search: "")) }
                Button("All recent files from today") { setCommand(.recent(daysAgo: 0, search: "")) }
                if !tools.shelf.files.isEmpty {
                    Button("Clear shelf") { tools.shelf = InboxCollection() }
                }
                Divider()
                Section("Filing history · Undo an action") {
                    if model.history.isEmpty { Text("No changes yet") }
                    ForEach(model.history.reversed(), id: \.id) { change in
                        Button(change.title + "…") {
                            model.undo(change)
                        }
                    }
                }
            } label: { Label("Tools", systemImage: "ellipsis.circle") }
            .fixedSize()
            Spacer(minLength: 0)
            if !selected.isEmpty {
                let pinned = selected.allSatisfy(tools.favourites.contains)
                Button { tools.updatePins(selected, remove: pinned) } label: {
                    Image(systemName: pinned ? "star.fill" : "star").foregroundStyle(palette.focus)
                }.help(pinned ? "Unpin selection" : "Pin selection to Favourites")
                    .accessibilityLabel(pinned ? "Unpin selection" : "Pin selection")
                if !selected.contains(where: { $0.url.hasDirectoryPath }) {
                    let onShelf = selected.allSatisfy(tools.shelf.contains)
                    Button(onShelf ? "Remove" : "+ Shelf") {
                        if onShelf { tools.shelf.remove(selected) } else { tools.shelf.add(selected) }
                    }.help(onShelf ? "Remove from shelf. Originals stay in place." : "Add to shelf")
                }
            }
        }
        .disabled(model.working)
        .font(TopBarTypography.font(13, weight: 800))
        .lineLimit(1)
    }

    func resizeHandle(width: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1)
            Capsule().fill(palette.focus.opacity(0.65)).frame(width: 4, height: 32)
        }
        .frame(width: 10).frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag in
            let start = splitStart ?? InboxLayout.listWidth(in: width, fraction: split)
            splitStart = start
            let newWidth = start + drag.translation.width
            let factor = InboxLayout.listWidth(in: width, fraction: newWidth / max(width, 1)) / max(width, 1)
            resizing = factor
        }.onEnded { _ in
            if let resizing { split = resizing }
            resizing = nil
            splitStart = nil
        })
        .onTapGesture(count: 2) { split = 0.44 }
        .help("Drag to resize the preview. Double-click to reset.")
        .accessibilityElement()
        .accessibilityLabel("File list width")
        .accessibilityValue("\(Int(InboxLayout.listWidth(in: width, fraction: split))) points")
        .accessibilityAdjustableAction { direction in
            split = InboxLayout.listWidth(in: width, fraction: split + (direction == .increment ? 0.04 : -0.04)) / max(1, width)
        }
    }

    @ViewBuilder
    func emptyTool(_ command: InboxCommand) -> some View {
        if !state.query.isEmpty {
            ContentUnavailableView("No matches", systemImage: "magnifyingglass", description: Text("Try a shorter search."))
        } else {
            switch command {
            case .shelf:
                ContentUnavailableView("Your shelf is empty", systemImage: "tray",
                    description: Text("Drag files onto Shelf above, or select files in any tab and click + Shelf."))
            case .favourites:
                VStack(spacing: 12) {
                    Image(systemName: "star").font(.largeTitle)
                    Text("Keep useful files and folders here.")
                    Button("Pin files or folders…") { tools.pickPins() }
                }
            case .duplicates:
                ContentUnavailableView("No matching copies", systemImage: "doc.on.doc",
                    description: Text("Click refresh to check the latest local downloads."))
            case .outputs:
                VStack(spacing: 12) {
                    Image(systemName: "calendar").font(.largeTitle)
                    Text("No saved outputs for this day.")
                    Button("Choose ChatGPT folder…") { tools.pickChatFolder() }
                }
            case .recent:
                ContentUnavailableView("No recent files for this day", systemImage: "calendar")
            }
        }
    }

    func toolSummary(_ command: InboxCommand) -> String {
        switch command {
        case .outputs:
            if tools.exportWarning { return "ChatGPT folder unavailable. Check access or choose another folder in Tools." }
            if tools.chatFolder == nil { return "Claude and labelled downloads · Choose a ChatGPT folder in Tools." }
            return "Saved outputs · ChatGPT folder · " + (tools.chatFolder?.lastPathComponent ?? "")
        case .recent: return "Recent sources · Singapore time"
        case .duplicates:
            return "\(tools.duplicates.examined) checked · \(tools.duplicates.skipped) skipped · Downloads and Telegram"
        case .favourites: return "Pin files and folders in Tools or select a file and click the star."
        case .shelf: return "Temporary collection · Originals stay in place."
        }
    }
}
