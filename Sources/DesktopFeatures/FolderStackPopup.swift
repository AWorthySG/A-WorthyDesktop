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

    /// Finder's pop-up: its open windows, each brought forward when clicked, then the usual places.
    static func showFinder() {
        let windows = AppWindows.current(FinderStack.bundleID)
        let home = FileManager.default.homeDirectoryForCurrentUser
        show(FinderStack.places(home: home), windows: windows.map(\.title),
             raise: { AppWindows.raise(windows[$0].element, of: FinderStack.bundleID) },
             footer: ("New Finder Window", home), empty: "No places")
    }

    /// A browser's pop-up: its open windows, each named by its current tab, then a new window.
    static func showWindows(of bundleID: String, at app: URL) {
        let windows = AppWindows.everyDesktop(bundleID)
        show([], windows: windows.map(\.title), raise: { windows[$0].raise() },
             footer: ("New Window", app), footerAction: { AppWindows.newWindow(bundleID, at: app) },
             empty: "No open windows")
    }

    static func show(_ urls: [URL], windows: [String] = [], raise: @escaping (Int) -> Void = { _ in },
                     footer: (title: String, url: URL), footerAction: (() -> Void)? = nil,
                     empty: String = "Nothing here yet") {
        if let last = justClosed, last.url == footer.url, Date().timeIntervalSince(last.at) < 0.6 {
            justClosed = nil
            return
        }
        close()
        let list = FolderStackList(urls: urls, windows: windows, footerTitle: footer.title, empty: empty,
                                   raise: { index in close(); raise(index) },
                                   open: { url in close(); NSWorkspace.shared.open(url) },
                                   openFooter: { close(); if let footerAction { footerAction() } else { NSWorkspace.shared.open(footer.url) } },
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
    let windows: [String]
    let footerTitle: String
    let empty: String
    let raise: (Int) -> Void
    let open: (URL) -> Void
    let openFooter: () -> Void
    let dragStarted: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if urls.isEmpty && windows.isEmpty {
                Text(empty)
                    .font(TopBarTypography.font(14, weight: 700))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if !windows.isEmpty {
                            heading("Open Windows")
                            ForEach(Array(windows.enumerated()), id: \.offset) { index, title in
                                FinderWindowRow(title: title, raise: { raise(index) })
                            }
                            if !urls.isEmpty { heading("Places") }
                        }
                        ForEach(urls, id: \.self) { url in
                            FolderStackRow(url: url, open: { open(url) }, dragStarted: dragStarted)
                        }
                    }
                }
                .frame(height: min(CGFloat(urls.count + windows.count) * 42 + (windows.isEmpty ? 0 : 56), 420))
            }
            Divider().padding(.vertical, 4)
            FolderStackFooter(title: footerTitle, open: openFooter)
        }
        .padding(8)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(TopBarTypography.font(12, weight: 800))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 26, alignment: .bottom)
    }
}

/// One of Finder's open windows; clicking brings it forward.
@MainActor
private struct FinderWindowRow: View {
    let title: String
    let raise: () -> Void
    @StateObject private var state = FolderStackRowState()

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                .resizable()
                .frame(width: 30, height: 30)
            Text(title)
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
        .onTapGesture(perform: raise)
        .help(title)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// An app's open windows, read through Accessibility, which the dock already uses for unread counts.
/// Without that permission the list is empty. Accessibility only sees the current desktop, so Safari
/// and Chrome are asked through their own scripting instead, which reaches every desktop.
@MainActor
enum AppWindows {
    struct Listed {
        let title: String
        let raise: () -> Void
    }

    /// Safari's or Chrome's windows on every desktop. If macOS has not let A-Worthy script the browser,
    /// this falls back to the windows Accessibility sees on the current desktop.
    static func everyDesktop(_ bundleID: String) -> [Listed] {
        guard running(bundleID) != nil else { return [] }   // scripting a closed browser would launch it
        if let source = BrowserWindows.listScript(bundleID), let output = run(source) {
            return BrowserWindows.parse(output).map { window in
                Listed(title: window.title) {
                    if let raise = BrowserWindows.raiseScript(bundleID, windowID: window.id) { _ = run(raise) }
                }
            }
        }
        return current(bundleID).map { window in Listed(title: window.title) { raise(window.element, of: bundleID) } }
    }

    /// Runs an AppleScript, returning its text result, or nil if it failed or macOS refused it.
    private static func run(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? (result?.stringValue ?? "") : nil
    }

    private static func running(_ bundleID: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }

    static func current(_ bundleID: String) -> [(element: AXUIElement, title: String)] {
        guard AXIsProcessTrusted(), let app = running(bundleID) else { return [] }
        var value: AnyObject?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                      kAXWindowsAttribute as CFString, &value)
        let windows = (value as? [AnyObject] ?? []).map { $0 as! AXUIElement }
        let titles = windows.map { window -> String? in
            var title: AnyObject?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return title as? String
        }
        return FinderStack.listedWindows(titles).map { (windows[$0.index], $0.title) }
    }

    /// Brings the window forward, out of the minimised row if need be.
    static func raise(_ window: AXUIElement, of bundleID: String) {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        running(bundleID)?.activate()
    }

    /// Opens a new window: by the app's own File ▸ New Window when it is running, otherwise by opening it.
    static func newWindow(_ bundleID: String, at url: URL) {
        guard let app = running(bundleID) else {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
            return
        }
        app.unhide()
        app.activate()
        if AXIsProcessTrusted(),
           let item = menuItem(titled: "New Window", in: AXUIElementCreateApplication(app.processIdentifier)) {
            AXUIElementPerformAction(item, kAXPressAction as CFString)
        } else {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    /// The menu bar's item with this title, searched through the top-level menus (File comes first).
    private static func menuItem(titled title: String, in app: AXUIElement) -> AXUIElement? {
        guard let bar = attribute(app, kAXMenuBarAttribute) else { return nil }
        let menus = (attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AnyObject] ?? []).map { $0 as! AXUIElement }
        for menu in menus {
            for list in (attribute(menu, kAXChildrenAttribute) as? [AnyObject] ?? []).map({ $0 as! AXUIElement }) {
                for item in (attribute(list, kAXChildrenAttribute) as? [AnyObject] ?? []).map({ $0 as! AXUIElement })
                where attribute(item, kAXTitleAttribute) as? String == title {
                    return item
                }
            }
        }
        return nil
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
