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

    static func listWidth(in width: CGFloat) -> CGFloat {
        max(360, (width * 0.44).rounded(.down))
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
    @Published private(set) var lastChange: InboxChange?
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
        if working { window?.makeKeyAndOrderFront(nil); return }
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
        panel.contentView = NSHostingView(rootView: InboxView(model: self, palette: palette, filter: filter))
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

    private func updateFiles() {
        // Match the existing recent-file limit in the combined view. The dedicated
        // Claude tab searches the entire tree, including older lesson materials.
        files = InboxFile.merge(local: local + claudeOutputs.files.prefix(100), indexed: documents)
    }

    func refresh() {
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
        let prompt = NSAlert()
        prompt.messageText = lastChange.kind == .rename ? "Restore the previous name?" : "Move the copy to the Bin?"
        let path = (lastChange.destination.path as NSString).abbreviatingWithTildeInPath
        prompt.informativeText = lastChange.kind == .rename
            ? path + "\nPrevious name · " + lastChange.source.lastPathComponent
            : path + "\nYour original stays in its folder."
        prompt.addButton(withTitle: "Undo " + lastChange.kind.rawValue)
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        change { try lastChange.undo(); return nil }
    }

    private func change(_ operation: @escaping @Sendable () throws -> InboxChange?) {
        guard !working else { return }
        working = true
        notice = "Working…"
        Task {
            defer { working = false }
            do {
                let completed = try await Task.detached(priority: .userInitiated, operation: operation).value
                lastChange = completed
                if let completed {
                    notice = completed.kind == .rename ? "Renamed to \(completed.destination.lastPathComponent)"
                        : "Copied to \((completed.destination.path as NSString).abbreviatingWithTildeInPath)"
                } else {
                    notice = "Change undone."
                }
                if window != nil { refresh() }
            } catch { notice = error.localizedDescription }
        }
    }
}

@MainActor
private final class InboxViewState: ObservableObject {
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

    init(filter: InboxFile.Filter) {
        self.filter = filter
    }
}

/// Let each label use its own width so both end tabs remain visible at 810 pt.
private struct InboxTabs: NSViewRepresentable {
    @Binding var filter: InboxFile.Filter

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
        tabs.selectedSegment = InboxFile.Filter.allCases.firstIndex(of: filter) ?? 0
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
    let palette: DesktopFeaturesPalette
    @StateObject private var state: InboxViewState
    @FocusState private var searching: Bool

    init(model: InboxPresentation, palette: DesktopFeaturesPalette, filter: InboxFile.Filter) {
        self.model = model
        self.palette = palette
        _state = StateObject(wrappedValue: InboxViewState(filter: filter))
    }

    private var isClaude: Bool { state.filter == .claudeOutputs }
    private var scanning: Bool { isClaude ? model.scanningClaude : model.scanning }
    private var unavailable: String {
        isClaude ? model.claudeOutputs.unavailable.joined(separator: ", ") : model.unavailable
    }

    var body: some View {
        let listing = isClaude
            ? InboxListing(subjects: model.claudeOutputs.subjects, search: state.query, expansion: state.expansion)
            : InboxListing(files: model.files.filter { $0.matches(state.filter, search: state.query) })
        let visible = listing.rows.compactMap(\.file)
        let selected = visible.filter { state.selection.contains($0.url) }
        VStack(spacing: 0) {
            header(listing)
            Divider()
            GeometryReader { area in
                HStack(spacing: 0) {
                    results(listing)
                        .frame(width: InboxLayout.listWidth(in: area.size.width))
                        .frame(maxHeight: .infinity)
                    Divider()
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
        .onAppear { searching = true }
        .onChange(of: state.query) { _, _ in state.resetSearchGroups() }
        .onChange(of: visible.map(\.url)) { _, visible in
            state.selection.formIntersection(visible)
        }
        .onExitCommand { model.hide() }
    }

    private func header(_ listing: InboxListing) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: DockStickers.shared["Shitbox"] ?? AWorthyIcon.image(.inbox, dark: palette.dark))
                    .resizable().scaledToFit().frame(width: 43, height: 43).accessibilityHidden(true)
                Text("A-Worthy Shitbox").font(TopBarTypography.font(24, weight: 950))
                Spacer()
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.focus)
                    TextField(isClaude ? "Search files and folders" : "Search file names", text: $state.query).textFieldStyle(.plain).focused($searching)
                    if !state.query.isEmpty {
                        Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).frame(width: 310)
                .background(palette.focus.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }
                    .help("Refresh files (⌘R)").accessibilityLabel("Refresh files")
                    .keyboardShortcut("r").disabled(scanning || model.working)
            }
            InboxTabs(filter: $state.filter).frame(maxWidth: .infinity)
            if isClaude {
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
            if scanning { ProgressView("Collecting files…") }
            else if isClaude && model.claudeOutputs.files.isEmpty {
                if unavailable.isEmpty {
                    ContentUnavailableView("No Claude outputs yet", systemImage: "folder",
                        description: Text("Save a file in this folder or a subfolder, then press ⌘R."))
                } else {
                    ContentUnavailableView("Folder unavailable", systemImage: "icloud.slash",
                        description: Text("Check that A-Worthy Claude Outputs is available in iCloud Drive, then press ⌘R."))
                }
            }
            else if state.filter == .photos && state.query.isEmpty {
                ContentUnavailableView("No photos yet", systemImage: "photo.on.rectangle",
                    description: Text("Save an image in Pictures or Downloads, then refresh with ⌘R."))
            } else {
                ContentUnavailableView("No matching files", systemImage: "tray",
                    description: Text(state.query.isEmpty ? "Try another category or refresh." : "Try a shorter file name."))
            }
        } else {
            InboxFileList(rows: listing.rows, selection: $state.selection, model: model, photos: state.filter == .photos,
                          grouped: isClaude, dark: palette.dark) { key in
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
        if selected.count > 1 {
            VStack(spacing: 16) {
                Image(systemName: "doc.on.doc").font(.system(size: 42)).foregroundStyle(palette.focus)
                Text("\(selected.count) files selected").font(TopBarTypography.font(20, weight: 900))
                Text("Drag the selection to a folder or app.").foregroundStyle(.secondary)
                dragHandle(selected)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(selected.map(\.url)) }
            }
            .padding(20).disabled(model.working)
        } else if let item = selected.first {
            VStack(spacing: 10) {
                if item.cloudOnly {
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
                        if let student = model.student {
                            Button("Student · \((student.path as NSString).abbreviatingWithTildeInPath)") { model.fileCopy(item, to: student) }
                        }
                        if let materials = model.materials {
                            Button("Materials · \((materials.path as NSString).abbreviatingWithTildeInPath)") { model.fileCopy(item, to: materials) }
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
        } else if isClaude {
            ContentUnavailableView("Choose a subject, then a date", systemImage: "folder",
                description: Text("Select a file to preview or drag it. Search opens matching groups automatically."))
        } else {
            ContentUnavailableView(state.filter == .photos ? "Choose a photo" : "Choose a file",
                systemImage: state.filter == .photos ? "photo.on.rectangle" : "doc.text.magnifyingglass",
                description: Text("Drag to a folder or app. Use ⌘-click or Shift-click to select several files."))
        }
    }

    private func footer(count: Int, subjects: Int) -> some View {
        HStack(spacing: 12) {
            if model.working || scanning { ProgressView().controlSize(.small) }
            if model.notice.isEmpty {
                if state.filter == .photos {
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
                Button("Undo " + latest.kind.rawValue, action: model.undo)
                    .disabled(model.working)
                    .help(latest.kind == .rename ? "Restore the previous name" : "Move only the unchanged copy to the Bin")
            }
        }
        .font(TopBarTypography.font(13, weight: 760))
        .padding(.horizontal, 18).frame(minHeight: 46)
    }
}
