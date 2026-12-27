import SwiftUI
import ImageIO
import DesktopCore

enum QuickTool: String, Identifiable, CaseIterable {
    case notes = "Quick notes", clips = "Clipboard history"
    var id: Self { self }
    var symbol: String { self == .notes ? "square.and.pencil" : "clipboard" }
    @MainActor static var request: QuickTool?
}

struct QuickNoteStore {
    let folder: URL

    private func url(_ desktop: Int) throws -> URL {
        guard (1...3).contains(desktop) else { throw CocoaError(.fileWriteInvalidFileName) }
        return folder.appendingPathComponent("Desktop \(desktop).txt")
    }

    func load(_ desktop: Int) throws -> String {
        let file = try url(desktop)
        do { return try String(contentsOf: file, encoding: .utf8) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return "" }
    }

    func save(_ text: String, desktop: Int) throws {
        let file = try url(desktop)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(text.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

struct QuickNotesView: View {
    let desktop: Int
    @SwiftUI.State private var text = ""
    @SwiftUI.State private var loaded = false
    @SwiftUI.State private var failed = false
    @FocusState private var editorFocused: Bool
    private let store = QuickNoteStore(folder: URL.applicationSupportDirectory.appending(path: "A-Worthy Desktop/Quick Notes", directoryHint: .isDirectory))

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Desktop \(desktop) · \(DockWorkspace.automatic(desktop: desktop).rawValue)", systemImage: "note.text")
                    .font(TopBarTypography.font(16, weight: 900))
                Spacer()
                if failed {
                    Text(loaded ? "Save failed. Copy this note before leaving." : "Couldn’t read this note.")
                        .foregroundStyle(.red)
                    Button("Retry") { if loaded { save(text) } else { load() } }
                } else {
                    Label("Saved on this Mac", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
            }
            TextEditor(text: Binding(get: { text }, set: { value in text = value; save(value) }))
                .focused($editorFocused)
                .disabled(!loaded)
                .font(TopBarTypography.font(17, weight: 650))
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Quick notes for Desktop \(desktop)")
                .padding(14)
                .background(.yellow.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(.yellow.opacity(0.32)) }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .onAppear(perform: load)
    }

    private func load() {
        guard !DesktopPrivacy.active else { return }
        do {
            text = try store.load(desktop)
            loaded = true
            failed = false
            editorFocused = true
        } catch { failed = true }
    }

    private func save(_ value: String) {
        guard loaded else { return }
        do { try store.save(value, desktop: desktop); failed = false }
        catch { failed = true }
    }
}

private struct ClipPreview: View {
    let value: QuickClip

    private var preview: CGImage? {
        guard case .image(let data, _) = value, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96
        ] as CFDictionary)
    }

    var body: some View {
        HStack(spacing: 12) {
            switch value {
            case .text(let value):
                Image(systemName: "text.alignleft").frame(width: 36)
                Text(verbatim: String(value.prefix(192))).lineLimit(2)
            case .files(let files):
                Image(systemName: "doc.on.doc").frame(width: 36)
                Text(verbatim: files.map(\.lastPathComponent).joined(separator: ", ")).lineLimit(2)
            case .image(let data, _):
                if let image = preview {
                    Image(decorative: image, scale: 2).resizable().scaledToFit().frame(width: 36, height: 36)
                } else { Image(systemName: "photo").frame(width: 36) }
                Text("Image · \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))")
            }
        }
    }
}

struct QuickClipsView: View {
    @ObservedObject private var clips = QuickClipboard.shared
    @SwiftUI.State private var failed = false
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Toggle("Keep history", isOn: Binding(get: { clips.enabled }, set: { $0 ? clips.enable() : clips.disable() }))
                    .toggleStyle(.switch)
                    .help("Turn off to stop capture and erase the history.")
                if clips.enabled {
                    Button(clips.paused ? "Resume" : "Pause", systemImage: clips.paused ? "play.fill" : "pause.fill", action: clips.togglePause)
                        .help("Pause new copies while keeping existing history until it expires.")
                }
                Spacer()
                Picker("Expire after", selection: Binding(get: { clips.minutes }, set: clips.setExpiry)) {
                    ForEach(QuickClipboard.choices, id: \.self) { duration in
                        Text("\(duration) min").tag(duration)
                    }
                }.fixedSize()
                Button("Clear history", action: clips.clear).disabled(clips.history.items.isEmpty)
                    .help("Leaves the current system clipboard intact.")
            }
            if !clips.enabled {
                VStack(spacing: 14) {
                    Image(systemName: "clipboard").font(.system(size: 38)).foregroundStyle(.secondary)
                    Text("Clipboard history is off").font(TopBarTypography.font(20, weight: 900))
                    Text("Enable to remember up to 20 recent copies of text, images and file references in memory on this Mac. Switching off, display sleep, classroom privacy or quitting clears the history.")
                    Text("Marked secrets and known password managers are skipped. Unmarked secrets may still be captured. Switch off before copying sensitive information.")
                        .foregroundStyle(.secondary)
                }.multilineTextAlignment(.center).padding(.horizontal, 36).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if clips.paused {
                    Text("Paused. Your existing copies will expire as usual.").foregroundStyle(.secondary)
                } else if clips.restricted {
                    Text("Capture paused. Check Paste from Other Apps access for A-Worthy Desktop in System Settings.")
                } else {
                    Text(failed ? "Couldn’t copy this item. Try another one." : "Choose an item to copy again, then paste with ⌘V. Turning off clears history.")
                        .foregroundStyle(.secondary)
                }
                if clips.history.items.isEmpty {
                    ContentUnavailableView("No recent copies", systemImage: "clipboard", description: Text("New copies appear here. Some private or large items are skipped."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(clips.history.items) { item in
                                HStack {
                                    Button {
                                        if clips.copy(item.id) { dismiss() } else { failed = true }
                                    } label: {
                                        HStack {
                                            ClipPreview(value: item.value)
                                            Spacer()
                                            Text(item.copied, style: .time).foregroundStyle(.secondary)
                                            Image(systemName: "doc.on.clipboard")
                                        }.frame(minHeight: 38).contentShape(Rectangle())
                                    }.buttonStyle(.plain).help("Copy and close the launcher")
                                    Button("Remove", systemImage: "xmark.circle", action: { clips.remove(item.id) })
                                        .labelStyle(.iconOnly).buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
            }
        }
        .font(TopBarTypography.font(14, weight: 700))
        .padding(.horizontal, 24).padding(.vertical, 14)
    }
}
