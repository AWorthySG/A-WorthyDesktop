import AppKit
import SwiftUI

@MainActor
final class InboxPresentation: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var files: [InboxFile] = []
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
    private var generation = UUID()
    private var local: [InboxFile] = []
    private var documents: [InboxFile] = []

    func show(student: URL?, materials: URL?, palette: DesktopFeaturesPalette) {
        if working { window?.makeKeyAndOrderFront(nil); return }
        self.student = student
        self.materials = materials
        notice = ""
        let panel = window ?? NSWindow(contentRect: .init(x: 0, y: 0, width: 960, height: 620),
                                       styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                       backing: .buffered, defer: true)
        panel.title = "A-Worthy Shitbox"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.delegate = self
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: InboxView(model: self, palette: palette))
        panel.contentMinSize = NSSize(width: 810, height: 510)
        if window == nil { panel.center() }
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
        index.stop()
        window = nil
        local = []
        documents = []
        files = []
    }

    func refresh() {
        scan?.cancel()
        let token = UUID()
        generation = token
        scanning = true
        unavailable = ""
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
            self.files = InboxFile.merge(local: result.files, indexed: self.documents)
            self.unavailable = result.unavailable.joined(separator: ", ")
            self.scanning = false
            self.scan = nil
        }
        index.refresh { [weak self] hits in
            guard let self, self.generation == token else { return }
            self.documents = hits
            self.files = InboxFile.merge(local: self.local, indexed: hits)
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
        FolderStackPopup.copy(file.url)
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
    @Published var filter = InboxFile.Filter.all
    @Published var selection: Set<URL> = []
}

private struct InboxView: View {
    @ObservedObject var model: InboxPresentation
    let palette: DesktopFeaturesPalette
    @StateObject private var state = InboxViewState()
    @FocusState private var searching: Bool

    var body: some View {
        let matches = model.files.filter { $0.matches(state.filter, search: state.query) }
        let selected = matches.filter { state.selection.contains($0.url) }
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                results(matches)
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                detail(selected)
                    .frame(minWidth: 395, maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.focus.opacity(0.035))
            }
            Divider()
            footer(count: matches.count)
        }
        .font(TopBarTypography.font(15, weight: 750))
        .background(Color(nsColor: palette.surface))
        .tint(palette.focus)
        .colorScheme(palette.dark ? .dark : .light)
        .onAppear { searching = true }
        .onChange(of: matches.map(\.url)) { _, visible in
            state.selection.formIntersection(visible)
        }
        .onExitCommand { model.hide() }
    }

    private var header: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: DockStickers.shared["Shitbox"] ?? AWorthyIcon.image(.inbox, dark: palette.dark))
                    .resizable().scaledToFit().frame(width: 43, height: 43).accessibilityHidden(true)
                Text("A-Worthy Shitbox").font(TopBarTypography.font(24, weight: 950))
                Spacer()
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.focus)
                    TextField("Search file names", text: $state.query).textFieldStyle(.plain).focused($searching)
                    if !state.query.isEmpty {
                        Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).frame(width: 310)
                .background(palette.focus.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }
                    .help("Refresh files (⌘R)").accessibilityLabel("Refresh files")
                    .keyboardShortcut("r").disabled(model.scanning || model.working)
            }
            Picker("Source or type", selection: $state.filter) {
                ForEach(InboxFile.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    @ViewBuilder
    private func results(_ matches: [InboxFile]) -> some View {
        if matches.isEmpty {
            if model.scanning { ProgressView("Collecting files…") }
            else if state.filter == .photos && state.query.isEmpty {
                ContentUnavailableView("No photos yet", systemImage: "photo.on.rectangle",
                    description: Text("Save an image in Pictures or Downloads, then refresh with ⌘R."))
            } else {
                ContentUnavailableView("No matching files", systemImage: "tray",
                    description: Text(state.query.isEmpty ? "Try another category or refresh." : "Try a shorter file name."))
            }
        } else {
            InboxFileList(files: matches, selection: $state.selection, model: model, photos: state.filter == .photos)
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
            VStack(spacing: 12) {
                QuickLookPreview(url: item.url).frame(minHeight: 100, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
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
            .disabled(model.working).padding(16)
        } else {
            ContentUnavailableView(state.filter == .photos ? "Choose a photo" : "Choose a file",
                systemImage: state.filter == .photos ? "photo.on.rectangle" : "doc.text.magnifyingglass",
                description: Text("Drag to a folder or app. Use ⌘-click or Shift-click to select several files."))
        }
    }

    private func footer(count: Int) -> some View {
        HStack(spacing: 12) {
            if model.working || model.scanning { ProgressView().controlSize(.small) }
            if model.notice.isEmpty {
                if state.filter == .photos {
                    Text(count == 1 ? "1 photo" : "\(count) photos").foregroundStyle(palette.focus)
                    Text("Local images · Pictures, Desktop, Downloads, Telegram and screenshots")
                        .foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(count == 1 ? "1 file" : "\(count) files").foregroundStyle(palette.focus)
                    Text("Latest 100 per source · Documents edited in the last 30 days")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(model.notice).lineLimit(2).help(model.notice)
            }
            Spacer()
            if !model.unavailable.isEmpty {
                Label("Unavailable", systemImage: "exclamationmark.triangle")
                    .help("Check Files and Folders access for " + model.unavailable)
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
