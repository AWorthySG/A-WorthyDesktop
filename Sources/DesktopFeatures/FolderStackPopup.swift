import AppKit
import DesktopCore
import SwiftUI

/// The list that opens when a dock folder is clicked: its newest items, as the macOS Dock's stacks do.
/// Click an item to open it, or drag it out and drop it anywhere a file can go (Finder, Mail, a browser
/// upload). Right-click offers Copy, for pasting into the whiteboard or the LMS, and Show in Finder.
@MainActor
enum FolderStackPopup {
    private static var panel: NSPanel?
    private static var shownFor: URL?
    private static var monitors: [Any] = []
    private static var dragging = false
    /// The folder whose pop-up the last click closed, so clicking its dock tile again closes it, not reopens it.
    private static var justClosed: (url: URL, at: Date)?

    static func show(_ folder: URL) {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        let items = contents.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return FolderStack.Item(url: url, date: values?.addedToDirectoryDate ?? values?.contentModificationDate,
                                    isHidden: values?.isHidden ?? false)
        }
        show(FolderStack.newest(items), footer: ("Open in Finder", folder))
    }

    static func show(_ urls: [URL], footer: (title: String, url: URL), empty: String = "Nothing here yet") {
        if let last = justClosed, last.url == footer.url, Date().timeIntervalSince(last.at) < 0.6 {
            justClosed = nil
            return
        }
        close()
        let list = FolderStackList(urls: urls, footerTitle: footer.title, empty: empty,
                                   open: { url in close(); NSWorkspace.shared.open(url) },
                                   openFooter: { close(); NSWorkspace.shared.open(footer.url) },
                                   dragStarted: { dragging = true })
        let host = FirstClickHostingView(rootView: list)
        let size = host.fittingSize
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let origin = FolderStack.popupOrigin(pointer: pointer, size: size, within: screen?.visibleFrame ?? .zero)
        let window = KeyablePanel(contentRect: NSRect(origin: origin, size: size),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.level = .popUpMenu
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.contentView = host
        window.orderFrontRegardless()
        window.makeKey()
        panel = window
        shownFor = footer.url
        watch()
    }

    static func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        dragging = false
        panel?.orderOut(nil)
        panel = nil
        shownFor = nil
    }

    /// Closes on a click anywhere else, on Escape, and once a drag out of the list has been dropped.
    private static func watch() {
        let clickedAway: (NSEvent) -> Void = { _ in
            if let url = shownFor { justClosed = (url, Date()) }
            close()
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: clickedAway) {
            monitors.append(global)
        }
        if let dropped = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { _ in
            if dragging { close() }
        }) {
            monitors.append(dropped)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .keyDown], handler: { event in
            switch event.type {
            case .keyDown where event.keyCode == 53:
                close()
                return nil
            case .leftMouseDown where event.window !== panel, .rightMouseDown where event.window !== panel:
                clickedAway(event)
            case .leftMouseUp where dragging && event.window !== panel:
                close()
            default:
                break
            }
            return event
        }) {
            monitors.append(local)
        }
    }

    /// Puts the file on the clipboard, with the picture itself for images, so browser apps can paste it.
    static func copy(_ url: URL) {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            item.setData(png, forType: .png)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    private final class KeyablePanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private final class FirstClickHostingView: NSHostingView<FolderStackList> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

/// The pop-up's rows: an icon and name for each item, then a link to the whole folder.
@MainActor
private struct FolderStackList: View {
    let urls: [URL]
    let footerTitle: String
    let empty: String
    let open: (URL) -> Void
    let openFooter: () -> Void
    let dragStarted: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if urls.isEmpty {
                Text(empty)
                    .font(TopBarTypography.font(14, weight: 700))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(urls, id: \.self) { url in
                            FolderStackRow(url: url, open: { open(url) }, dragStarted: dragStarted)
                        }
                    }
                }
                .frame(height: min(CGFloat(urls.count) * 42, 420))
            }
            Divider().padding(.vertical, 4)
            FolderStackFooter(title: footerTitle, open: openFooter)
        }
        .padding(8)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12)))
    }
}

@MainActor
private final class FolderStackRowState: ObservableObject {
    @Published var hovering = false
}

@MainActor
private struct FolderStackRow: View {
    let url: URL
    let open: () -> Void
    let dragStarted: () -> Void
    @StateObject private var state = FolderStackRowState()

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 30, height: 30)
            Text(url.lastPathComponent)
                .font(TopBarTypography.font(14, weight: 700))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(state.hovering ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { state.hovering = $0 }
        .onTapGesture(perform: open)
        .onDrag {
            dragStarted()
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        }
        .contextMenu {
            Button("Open") { open() }
            Button("Copy") { FolderStackPopup.copy(url) }
            Button("Show in Finder") {
                FolderStackPopup.close()
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        .help(url.lastPathComponent)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

@MainActor
private struct FolderStackFooter: View {
    let title: String
    let open: () -> Void
    @StateObject private var state = FolderStackRowState()

    var body: some View {
        Button(action: open) {
            Text(title)
                .font(TopBarTypography.font(14, weight: 800))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(state.hovering ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { state.hovering = $0 }
    }
}
