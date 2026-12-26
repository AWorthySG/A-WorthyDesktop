import AppKit
import ApplicationServices
import DesktopCore
import QuickLookThumbnailing
import ScreenCaptureKit
import SwiftUI

/// The list that opens when a dock folder is clicked: its newest items, as the macOS Dock's stacks do.
/// Click an item to open it, or drag it out and drop it anywhere a file can go (Finder, Mail, a browser
/// upload). Right-click offers Copy, for pasting into the whiteboard or the LMS, and Show in Finder.
/// Apps use the same list for their open windows: browsers with their tabs, each with a close button.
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
        let home = FileManager.default.homeDirectoryForCurrentUser
        let bundleID = FinderStack.bundleID
        show(FinderStack.places(home: home), windows: AppWindows.listed(bundleID), reload: { AppWindows.listed(bundleID) },
             notices: Permissions.notices(for: bundleID), footer: ("New Finder Window", home), empty: "No places")
    }

    /// An app's pop-up: its open windows (a browser's on every desktop, with their tabs), then a new window,
    /// and for a browser the windows it had open last time, when there are none now.
    static func showWindows(of bundleID: String, at app: URL, windows: [AppWindows.Listed]) {
        let saved = windows.isEmpty ? BrowserSessions.last(bundleID) : []
        let reopen = saved.isEmpty ? nil : (title: BrowserSessions.reopenTitle(saved), action: { BrowserSessions.reopen(bundleID) })
        show([], windows: windows, reload: { AppWindows.listed(bundleID) }, notices: Permissions.notices(for: bundleID),
             footer: ("New Window", app), footerAction: { AppWindows.newWindow(bundleID, at: app) }, extra: reopen,
             empty: "No open windows")
    }

    static func show(_ urls: [URL], windows: [AppWindows.Listed] = [], reload: @escaping () -> [AppWindows.Listed] = { [] },
                     notices: [Permissions.Notice] = [],
                     footer: (title: String, url: URL), footerAction: (() -> Void)? = nil,
                     extra: (title: String, action: () -> Void)? = nil,
                     empty: String = "Nothing here yet") {
        if let last = justClosed, last.url == footer.url, Date().timeIntervalSince(last.at) < 0.6 {
            justClosed = nil
            return
        }
        close()
        let content = PopupWindows(windows: windows, reload: reload)
        let list = FolderStackList(urls: urls, content: content, notices: notices, footerTitle: footer.title,
                                   extraTitle: extra?.title, empty: empty,
                                   open: { url in close(); NSWorkspace.shared.open(url) },
                                   openFooter: { close(); if let footerAction { footerAction() } else { NSWorkspace.shared.open(footer.url) } },
                                   openExtra: { close(); extra?.action() },
                                   fix: { notice in close(); Permissions.fix(notice) },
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
        FilePreview.reset()
        WindowPreview.hide()
        panel?.orderOut(nil)
        panel = nil
        shownFor = nil
    }

    /// Shows a picture of the window beside the pop-up while the pointer is over its row.
    static func preview(_ window: AppWindows.Listed?) {
        guard !DesktopPrivacy.active, let window, let key = window.preview, let frame = panel?.frame else { return WindowPreview.hide() }
        WindowPreview.show(key, beside: frame)
    }

    /// Where the pop-up is on screen, for placing pictures beside it.
    static var frame: NSRect? { panel?.frame }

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
    static func copy(_ url: URL, includeImage: Bool = true) {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if includeImage, let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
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

/// The windows a pop-up lists, read again after one is closed, since closing a tab renumbers the rest.
@MainActor
final class PopupWindows: ObservableObject {
    @Published private(set) var windows: [AppWindows.Listed]
    @Published var query = ""
    private let reload: () -> [AppWindows.Listed]

    init(windows: [AppWindows.Listed], reload: @escaping () -> [AppWindows.Listed]) {
        self.windows = windows
        self.reload = reload
    }

    func closed() {
        WindowPreview.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.windows = self.reload()
        }
    }
}

/// The pop-up's rows: notices about missing permissions, an optional search field, the app's windows,
/// the folder's items, then links at the bottom.
@MainActor
private struct FolderStackList: View {
    let urls: [URL]
    @ObservedObject var content: PopupWindows
    let notices: [Permissions.Notice]
    let footerTitle: String
    let extraTitle: String?
    let empty: String
    let open: (URL) -> Void
    let openFooter: () -> Void
    let openExtra: () -> Void
    let fix: (Permissions.Notice) -> Void
    let dragStarted: () -> Void
    @FocusState private var searching: Bool

    private var rowCount: Int { urls.count + content.windows.reduce(0) { $0 + 1 + $1.shownTabs.count } }

    /// The list's height, fixed when the pop-up opens so typing a search does not resize it.
    private var listHeight: CGFloat {
        let tabs = content.windows.reduce(0) { $0 + $1.shownTabs.count }
        let headings = content.windows.isEmpty ? 0 : (urls.isEmpty ? 1 : 2)
        return min(CGFloat(urls.count + content.windows.count) * 42 + CGFloat(tabs) * 32 + CGFloat(headings) * 28, 420)
    }

    private var shownWindows: [AppWindows.Listed] {
        content.windows.compactMap { window in
            if PopupSearch.matches(content.query, window.title) { return window }
            let tabs = window.tabs.filter { PopupSearch.matches(content.query, $0.title) }
            return tabs.isEmpty ? nil : window.with(tabs: tabs)
        }
    }

    private var shownURLs: [URL] { urls.filter { PopupSearch.matches(content.query, $0.lastPathComponent) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(notices) { notice in
                NoticeRow(notice: notice) { fix(notice) }
            }
            if !notices.isEmpty { Divider().padding(.vertical, 4) }
            if rowCount >= PopupSearch.minimumRows {
                TextField("Search", text: $content.query)
                    .textFieldStyle(.roundedBorder)
                    .font(TopBarTypography.font(14, weight: 700))
                    .focused($searching)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                    .onAppear { searching = true }
            }
            if urls.isEmpty && content.windows.isEmpty {
                Text(empty)
                    .font(TopBarTypography.font(14, weight: 700))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        let windows = shownWindows, files = shownURLs
                        if !windows.isEmpty {
                            heading("Open Windows")
                            ForEach(windows) { window in
                                WindowRow(window: window, content: content)
                                ForEach(window.shownTabs) { tab in
                                    TabRow(tab: tab, content: content)
                                }
                            }
                            if !files.isEmpty { heading("Places") }
                        }
                        ForEach(files, id: \.self) { url in
                            FolderStackRow(url: url, open: { open(url) }, dragStarted: dragStarted)
                        }
                        if windows.isEmpty && files.isEmpty {
                            Text("No matches")
                                .font(TopBarTypography.font(14, weight: 700))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                        }
                    }
                }
                .frame(height: listHeight)
            }
            Divider().padding(.vertical, 4)
            if let extraTitle { FolderStackFooter(title: extraTitle, open: openExtra) }
            FolderStackFooter(title: footerTitle, open: openFooter)
        }
        .padding(8)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12)))
        .onHover { if !$0 { FolderStackPopup.preview(nil) } }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(TopBarTypography.font(12, weight: 800))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 26, alignment: .bottom)
    }
}

/// A missing permission, with a button that opens the right page of System Settings.
@MainActor
private struct NoticeRow: View {
    let notice: Permissions.Notice
    let fix: () -> Void
    @StateObject private var state = FolderStackRowState()

    var body: some View {
        Button(action: fix) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.text)
                        .font(TopBarTypography.font(13, weight: 700))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(notice.button)
                        .font(TopBarTypography.font(13, weight: 800))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(state.hovering ? Color.accentColor.opacity(0.14) : Color.yellow.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { state.hovering = $0 }
    }
}

/// One open window; clicking brings it forward, and the cross that appears on hover closes it.
@MainActor
private struct WindowRow: View {
    let window: AppWindows.Listed
    @ObservedObject var content: PopupWindows
    @StateObject private var state = FolderStackRowState()

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: window.icon)
                .resizable()
                .frame(width: 30, height: 30)
            Text(window.title)
                .font(TopBarTypography.font(14, weight: 700))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if state.hovering { CloseButton(label: "Close window") { window.close(); content.closed() } }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(state.hovering ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hovering in
            state.hovering = hovering
            FolderStackPopup.preview(hovering ? window : nil)
        }
        .onTapGesture { FolderStackPopup.close(); window.raise() }
        .help(window.title)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(window.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Close window") { window.close(); content.closed() }
    }
}

/// A browser tab under its window, indented; the active one is marked.
@MainActor
private struct TabRow: View {
    let tab: AppWindows.ListedTab
    @ObservedObject var content: PopupWindows
    @StateObject private var state = FolderStackRowState()

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tab.active ? Color.accentColor : Color.secondary.opacity(0.35))
                .frame(width: 6, height: 6)
            Text(tab.title)
                .font(TopBarTypography.font(13, weight: tab.active ? 800 : 600))
                .foregroundStyle(tab.active ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if state.hovering { CloseButton(label: "Close tab") { tab.close(); content.closed() } }
        }
        .padding(.leading, 34)
        .padding(.trailing, 8)
        .frame(height: 30)
        .background(state.hovering ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { state.hovering = $0 }
        .onTapGesture { FolderStackPopup.close(); tab.select() }
        .help(tab.title)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title + (tab.active ? ", current tab" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Close tab") { tab.close(); content.closed() }
    }
}

@MainActor
private struct CloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// An app's open windows, read through Accessibility, which the dock already uses for unread counts.
/// Without that permission the list is empty. Accessibility only sees the current desktop, so Safari
/// and Chrome are asked through their own scripting instead, which reaches every desktop and lists tabs.
@MainActor
enum AppWindows {
    struct ListedTab: Identifiable {
        let id: Int
        let title: String
        let active: Bool
        let select: () -> Void
        let close: () -> Void
    }

    struct Listed: Identifiable {
        let id: String
        let title: String
        let icon: NSImage
        /// A browser window's tabs; empty for other apps.
        let tabs: [ListedTab]
        /// Tabs are listed under a window only when it has more than one.
        private(set) var listsTabs: Bool
        /// What to look for to picture the window: its app and title.
        let preview: WindowPreview.Key?
        let raise: () -> Void
        let close: () -> Void

        init(id: String, title: String, icon: NSImage, tabs: [ListedTab], preview: WindowPreview.Key?,
             raise: @escaping () -> Void, close: @escaping () -> Void) {
            self.id = id
            self.title = title
            self.icon = icon
            self.tabs = tabs
            listsTabs = tabs.count > 1
            self.preview = preview
            self.raise = raise
            self.close = close
        }

        var shownTabs: [ListedTab] { listsTabs ? tabs : [] }

        /// The same window with only some of its tabs, as a search leaves it.
        func with(tabs: [ListedTab]) -> Listed {
            var copy = Listed(id: id, title: title, icon: icon, tabs: tabs, preview: preview, raise: raise, close: close)
            copy.listsTabs = listsTabs
            return copy
        }
    }

    nonisolated static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome"]

    /// The app's open windows, as the pop-up lists them.
    static func listed(_ bundleID: String) -> [Listed] {
        browsers.contains(bundleID) ? everyDesktop(bundleID) : current(bundleID).enumerated().map { index, window in
            Listed(id: "\(index)-\(window.title)", title: window.title, icon: icon(bundleID), tabs: [],
                   preview: .init(bundleID: bundleID, title: window.title),
                   raise: { raise(window.element, of: bundleID) }, close: { close(window.element) })
        }
    }

    /// Safari's or Chrome's windows on every desktop, with their tabs. If macOS has not let A-Worthy script
    /// the browser, this falls back to the windows Accessibility sees on the current desktop.
    static func everyDesktop(_ bundleID: String) -> [Listed] {
        guard running(bundleID) != nil else { return [] }   // scripting a closed browser would launch it
        if let source = BrowserWindows.tabsScript(bundleID), let output = run(source) {
            let windows = BrowserWindows.parseTabs(output)
            BrowserSessions.record(bundleID, windows: windows)
            return windows.map { window in
                let tabs = window.tabs.map { tab in
                    ListedTab(id: tab.index, title: tab.title, active: tab.active,
                              select: { BrowserWindows.selectTabScript(bundleID, windowID: window.id, tabIndex: tab.index).map { _ = run($0) } },
                              close: { BrowserWindows.closeTabScript(bundleID, windowID: window.id, tabIndex: tab.index).map { _ = run($0) } })
                }
                return Listed(id: "\(window.id)", title: window.title, icon: icon(bundleID), tabs: tabs,
                              preview: .init(bundleID: bundleID, title: window.title),
                              raise: { BrowserWindows.raiseScript(bundleID, windowID: window.id).map { _ = run($0) } },
                              close: { BrowserWindows.closeWindowScript(bundleID, windowID: window.id).map { _ = run($0) } })
            }
        }
        return current(bundleID).enumerated().map { index, window in
            Listed(id: "\(index)-\(window.title)", title: window.title, icon: icon(bundleID), tabs: [],
                   preview: .init(bundleID: bundleID, title: window.title),
                   raise: { raise(window.element, of: bundleID) }, close: { close(window.element) })
        }
    }

    /// Finder's windows show a folder; other apps' show the app's icon.
    private static func icon(_ bundleID: String) -> NSImage {
        if bundleID == FinderStack.bundleID { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .application)
    }

    /// Runs an AppleScript, returning its text result, or nil if it failed or macOS refused it.
    static func run(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? (result?.stringValue ?? "") : nil
    }

    static func running(_ bundleID: String) -> NSRunningApplication? {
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
        // Only standard windows: palettes, sheets and panels are left out.
        let windows = (value as? [AnyObject] ?? []).map { $0 as! AXUIElement }.filter { window in
            let subrole = attribute(window, kAXSubroleAttribute) as? String
            return subrole == nil || subrole == kAXStandardWindowSubrole
        }
        let titles = windows.map { attribute($0, kAXTitleAttribute) as? String }
        return FinderStack.listedWindows(titles).map { (windows[$0.index], $0.title) }
    }

    /// Brings the window forward, out of the minimised row if need be.
    static func raise(_ window: AXUIElement, of bundleID: String) {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        running(bundleID)?.activate()
    }

    /// Presses the window's own close button, so the app can ask about unsaved changes as usual.
    static func close(_ window: AXUIElement) {
        guard let button = attribute(window, kAXCloseButtonAttribute) else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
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

/// The browser windows open before a restart or quit, kept so the dock can offer them again.
/// Only ordinary web addresses are kept, never private windows, and only on this Mac.
@MainActor
enum BrowserSessions {
    private static func key(_ kind: String, _ bundleID: String) -> String { "BrowserSession\(kind).\(bundleID)" }

    /// Saves what is open now, unless nothing is: quitting must not wipe the last session.
    static func record(_ bundleID: String, windows: [BrowserWindows.Window]) {
        let session = BrowserWindows.session(windows)
        guard !session.isEmpty else { return }
        UserDefaults.standard.set(session, forKey: key("Current", bundleID))
    }

    /// Reads each running browser now and then, if macOS already lets A-Worthy script it.
    static func snapshot() {
        for id in AppWindows.browsers where AppWindows.running(id) != nil && Permissions.automation(id) == .allowed {
            if let source = BrowserWindows.tabsScript(id), let output = AppWindows.run(source) {
                record(id, windows: BrowserWindows.parseTabs(output))
            }
        }
    }

    /// Once the browser has quit, or the Mac has restarted, what was open becomes the session to offer.
    static func promote(_ bundleID: String) {
        guard let current = UserDefaults.standard.array(forKey: key("Current", bundleID)) else { return }
        UserDefaults.standard.set(current, forKey: key("Last", bundleID))
        UserDefaults.standard.removeObject(forKey: key("Current", bundleID))
    }

    static func last(_ bundleID: String) -> [[String]] {
        UserDefaults.standard.array(forKey: key("Last", bundleID)) as? [[String]] ?? []
    }

    static func reopenTitle(_ session: [[String]]) -> String {
        let tabs = session.reduce(0) { $0 + $1.count }
        let windows = session.count == 1 ? "1 Window" : "\(session.count) Windows"
        return "Reopen \(windows) from Last Time (\(tabs) \(tabs == 1 ? "tab" : "tabs"))"
    }

    static func reopen(_ bundleID: String) {
        guard let script = BrowserWindows.reopenScript(bundleID, session: last(bundleID)) else { return }
        if AppWindows.run(script) != nil { UserDefaults.standard.removeObject(forKey: key("Last", bundleID)) }
    }
}

/// The permissions the dock's window lists rely on, and where in System Settings to turn each on.
@MainActor
enum Permissions {
    enum Automation { case allowed, denied, notAsked, notRunning }

    struct Notice: Identifiable, Equatable {
        enum Kind { case accessibility, automation, screenRecording }
        let kind: Kind
        let text: String
        let button: String
        var id: String { text }
    }

    /// Whether macOS lets A-Worthy script the app, checked without asking.
    static func automation(_ bundleID: String) -> Automation {
        var target = AEAddressDesc()
        let bytes = Array(bundleID.utf8)
        guard AECreateDesc(typeApplicationBundleID, bytes, bytes.count, &target) == noErr else { return .notAsked }
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(procNotFound): return .notRunning
        default: return .notAsked
        }
    }

    /// What is missing for this app's pop-up, most important first.
    static func notices(for bundleID: String) -> [Notice] {
        var notices: [Notice] = []
        let browser = AppWindows.browsers.contains(bundleID)
        let name = bundleID == FinderStack.bundleID ? "Finder" : bundleID == "com.apple.Safari" ? "Safari" : "Chrome"
        if browser, automation(bundleID) == .denied {
            notices.append(Notice(kind: .automation, text: "A-Worthy can't see \(name) windows on other desktops.",
                                  button: "Allow in Automation settings"))
        } else if !AXIsProcessTrusted(), !browser || automation(bundleID) != .allowed {
            notices.append(Notice(kind: .accessibility, text: "Turn on Accessibility for A-Worthy to list open windows.",
                                  button: "Open Accessibility settings"))
        }
        if !CGPreflightScreenCaptureAccess() {
            notices.append(Notice(kind: .screenRecording, text: "Turn on Screen Recording to see window previews.",
                                  button: "Open Screen Recording settings"))
        }
        return notices
    }

    /// The tile's warning, for the apps whose click lists windows, when what they most need is missing.
    static func tileWarning(for bundleID: String) -> String? {
        guard FinderStack.windowListingApps.contains(bundleID) else { return nil }
        return notices(for: bundleID).first { $0.kind != .screenRecording }?.text
    }

    static func fix(_ notice: Notice) {
        let pane: String
        switch notice.kind {
        case .accessibility:
            DockBadgeReader.requestAccess()
            pane = "Privacy_Accessibility"
        case .automation: pane = "Privacy_Automation"
        case .screenRecording:
            if CGRequestScreenCaptureAccess() { return }
            pane = "Privacy_ScreenCapture"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A picture of a window, shown beside the pop-up while its row is hovered. Needs Screen Recording.
@MainActor
enum WindowPreview {
    struct Key: Equatable, Sendable {
        let bundleID: String
        let title: String
    }

    private static var panel: NSPanel?
    private static var showing: Key?
    private static var cache: [String: (image: NSImage, at: Date)] = [:]

    static func show(_ key: Key, beside frame: NSRect) {
        guard CGPreflightScreenCaptureAccess() else { return }
        showing = key
        let cacheKey = key.bundleID + "\n" + key.title
        if let hit = cache[cacheKey], Date().timeIntervalSince(hit.at) < 20 {
            return present(hit.image, beside: frame)
        }
        Task { @MainActor in
            guard let image = await capture(key) else { return }
            let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            cache[cacheKey] = (picture, Date())
            if showing == key { present(picture, beside: frame) }
        }
    }

    static func hide() {
        showing = nil
        panel?.orderOut(nil)
    }

    static func present(_ image: NSImage, beside frame: NSRect, within box: NSSize = NSSize(width: 360, height: 240)) {
        let fit = min(box.width / max(image.size.width, 1), box.height / max(image.size.height, 1), 1)
        let size = NSSize(width: (image.size.width * fit).rounded(), height: (image.size.height * fit).rounded())
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame ?? .zero
        let pad: CGFloat = 8
        var x = frame.maxX + pad
        if x + size.width + pad * 2 > screen.maxX { x = frame.minX - pad - size.width - pad * 2 }
        let y = min(frame.maxY - size.height - pad * 2, screen.maxY - size.height - pad * 2)
        let rect = NSRect(x: x, y: max(y, screen.minY), width: size.width + pad * 2, height: size.height + pad * 2)
        let window = panel ?? makePanel()
        window.setFrame(rect, display: false)
        let view = NSImageView(frame: NSRect(origin: .zero, size: rect.size).insetBy(dx: pad, dy: pad))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        let back = NSVisualEffectView(frame: NSRect(origin: .zero, size: rect.size))
        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 12
        back.addSubview(view)
        window.contentView = back
        window.orderFrontRegardless()
        panel = window
    }

    private static func makePanel() -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return window
    }

    /// Finds the window by its app and title (browsers may add their name to it) and takes a picture of it.
    nonisolated private static func capture(_ key: Key) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return nil }
        let candidates = content.windows.filter { $0.owningApplication?.bundleIdentifier == key.bundleID && $0.frame.width > 80 }
        guard let window = candidates.first(where: { $0.title == key.title })
                ?? candidates.first(where: { ($0.title ?? "").contains(key.title) }) else { return nil }
        let configuration = SCStreamConfiguration()
        let scale: CGFloat = 2
        let fit = min(360 / max(window.frame.width, 1), 240 / max(window.frame.height, 1), 1)
        configuration.width = Int(window.frame.width * fit * scale)
        configuration.height = Int(window.frame.height * fit * scale)
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                           configuration: configuration)
    }
}

/// A Quick Look picture of a file, shown beside the pop-up after the pointer rests on its row.
/// Pictures are made one at a time, off the main thread, and forgotten when the pop-up closes.
@MainActor
enum FilePreview {
    private static var cache: [URL: NSImage] = [:]
    private static var pending: Task<Void, Never>?
    private static var showing: URL?

    static func hover(_ url: URL, inside: Bool) {
        pending?.cancel()
        pending = nil
        guard inside else {
            if showing == url { showing = nil; WindowPreview.hide() }
            return
        }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard !DesktopPrivacy.active, FilePreviewRule.shouldPreview(url, isFolder: isFolder) else { return }
        showing = url
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        pending = Task { @MainActor in
            try? await Task.sleep(for: FilePreviewRule.hoverDelay)
            guard !Task.isCancelled, showing == url else { return }
            let image: NSImage
            if let hit = cache[url] {
                image = hit
            } else {
                guard let picture = await thumbnail(url, scale: scale), !Task.isCancelled, showing == url else { return }
                image = NSImage(cgImage: picture, size: NSSize(width: CGFloat(picture.width) / scale,
                                                               height: CGFloat(picture.height) / scale))
                cache[url] = image
            }
            guard let frame = FolderStackPopup.frame else { return }
            let side = FilePreviewRule.side
            WindowPreview.present(image, beside: frame, within: NSSize(width: side, height: side))
        }
    }

    static func reset() {
        pending?.cancel()
        pending = nil
        showing = nil
        cache = [:]
    }

    /// Asks Quick Look for a real picture of the file; returns nil when it only has an icon.
    nonisolated private static func thumbnail(_ url: URL, scale: CGFloat) async -> CGImage? {
        let side = FilePreviewRule.side
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                   scale: scale, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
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
        .onHover { inside in
            state.hovering = inside
            FilePreview.hover(url, inside: inside)
        }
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
