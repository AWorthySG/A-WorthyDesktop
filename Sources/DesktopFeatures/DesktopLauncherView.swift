import CryptoKit
import DesktopCore
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

/// One row in the launcher: an application or a folder, document or website shortcut.
enum LauncherItem: Identifiable {
    case app(LauncherEntry)
    case shortcut(LauncherShortcut)
    /// A reminder typed as "remind …".
    case reminder(QuickReminder)
    /// The lesson link for a lesson under way or about to start.
    case join(AgendaEvent, URL)
    /// A student or class folder from the student folders location.
    case studentFolder(String, URL)

    private static let reminderID = UUID(uuidString: "6A0F1E2C-0004-4A57-9C1D-00000000B001")!
    private static let joinID = UUID(uuidString: "6A0F1E2C-0004-4A57-9C1D-00000000B002")!

    var id: UUID {
        switch self {
        case .app(let entry): entry.id
        case .shortcut(let shortcut): shortcut.id
        case .reminder: Self.reminderID
        case .join: Self.joinID
        case .studentFolder(_, let url):
            // Stable across redraws, so the keyboard selection stays on the same folder.
            UUID(uuid: Array(Insecure.MD5.hash(data: Data(url.path.utf8))).withUnsafeBytes { $0.load(as: uuid_t.self) })
        }
    }

    var name: String {
        switch self {
        case .app(let entry): entry.name
        case .shortcut(let shortcut): shortcut.name
        case .reminder(let reminder):
            "Remind me: " + reminder.title
                + (reminder.due.map { " · " + $0.formatted(.dateTime.weekday(.abbreviated).hour().minute()) } ?? "")
        case .join(let event, _): "Join " + event.title
        case .studentFolder(let name, _): name
        }
    }
}

/// The assistant's conversation in the launcher, with the approval card for actions that change things.
@MainActor
private struct AssistantPanel: View {
    @ObservedObject var session: AssistantSession
    let palette: DesktopFeaturesPalette
    let keySaved: Bool
    let openSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("A-Worthy Assistant", systemImage: "sparkles")
                    .font(featureFont(size: 14, weight: .heavy))
                    .foregroundStyle(palette.focus)
                Spacer()
                if session.working {
                    ProgressView().controlSize(.small)
                    Button("Stop", action: session.stop)
                }
                Button("New Conversation", systemImage: "square.and.pencil", action: session.reset)
                    .disabled(session.working)
            }
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if session.entries.isEmpty {
                            Text(keySaved ? "Type what you want done and press Return." : "Add your Anthropic API key to start.")
                                .foregroundStyle(.secondary)
                            if !keySaved, let openSettings {
                                Button("Open Companion Settings", action: openSettings)
                            }
                        }
                        ForEach(session.entries) { entry in
                            bubble(entry).id(entry.id)
                        }
                        if let approval = session.approval {
                            approvalCard(approval).id(approval.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                .onChange(of: session.entries.count) {
                    if let last = session.entries.last { withAnimation { scroller.scrollTo(last.id, anchor: .bottom) } }
                }
                .onChange(of: session.approval?.id) {
                    if let id = session.approval?.id { withAnimation { scroller.scrollTo(id, anchor: .bottom) } }
                }
            }
            Text("What you type, and the file names and calendar items the assistant looks up, are sent to Anthropic.")
                .font(featureFont(size: 10))
                .foregroundStyle(.secondary)
        }
        .font(featureFont(size: 13))
    }

    @ViewBuilder
    private func bubble(_ entry: AssistantEntry) -> some View {
        switch entry.kind {
        case .user:
            Text(entry.text)
                .font(featureFont(size: 13, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(palette.focus.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            Text(entry.text).textSelection(.enabled)
        case .action:
            Label(entry.text, systemImage: "checkmark.circle.fill")
                .font(featureFont(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        case .failure:
            Label(entry.text, systemImage: "exclamationmark.triangle.fill")
                .font(featureFont(size: 12, weight: .semibold))
                .foregroundStyle(palette.focus)
        }
    }

    private func approvalCard(_ approval: AssistantSession.Approval) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Allow this?").font(featureFont(size: 12, weight: .heavy)).foregroundStyle(.secondary)
            Text(approval.summary).font(featureFont(size: 14, weight: .semibold))
            HStack {
                Button("Deny") { session.decide(false) }
                // No keyboard shortcut: approving a change always takes a deliberate click.
                Button("Allow") { session.decide(true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.focus, lineWidth: 2) }
    }
}

/// One row in the Spotlight-style results.
enum SearchRow: Identifiable {
    case launcher(LauncherItem)
    case file(SpotlightHit)
    case calculation(String, String)
    case definition(String, String)
    case web(String, URL)
    /// Hand the text to the launcher assistant.
    case ask(String)

    var id: String {
        switch self {
        case .launcher(let item): "launcher:" + item.id.uuidString
        case .file(let hit): "file:" + hit.id
        case .calculation: "calculation"
        case .definition: "definition"
        case .web(_, let url): "web:" + url.absoluteString
        case .ask: "ask"
        }
    }

    var title: String {
        switch self {
        case .launcher(let item): item.name
        case .file(let hit): hit.name
        case .calculation(_, let result): "= " + result
        case .definition(let word, _): word
        case .web(let title, _): title
        case .ask(let request): "Ask A-Worthy: " + (request.isEmpty ? "…" : request)
        }
    }

    var detail: String? {
        switch self {
        case .file(let hit):
            hit.url.deletingLastPathComponent().path.replacingOccurrences(of: URL.homeDirectory.path, with: "~")
        case .calculation: "Press Return to copy"
        case .definition(_, let text): text.components(separatedBy: .newlines).first
        case .web(_, let url): url.host
        case .ask: "Have the assistant do it on your Mac"
        case .launcher(let item):
            switch item {
            case .app: "Application in your launcher"
            case .shortcut(let shortcut): shortcut.kind == .website ? shortcut.location : "Launcher shortcut"
            case .studentFolder: "Student folder"
            case .join: "Open the lesson link"
            case .reminder: "Add to Reminders"
            }
        }
    }

    /// The file behind the row, for Quick Look and Reveal in Finder.
    var fileURL: URL? {
        switch self {
        case .file(let hit): hit.url
        case .launcher(.app(let entry)): entry.applicationURL()
        case .launcher(.studentFolder(_, let url)): url
        case .launcher(.shortcut(let shortcut)) where shortcut.kind != .website:
            URL(fileURLWithPath: shortcut.location)
        default: nil
        }
    }
}

struct SpotlightSection: Identifiable {
    let title: String
    let rows: [SearchRow]
    var id: String { title }
}

extension LauncherItem {
    /// Rows that do something other than open an item.
    var isAction: Bool {
        switch self {
        case .reminder, .join: true
        default: false
        }
    }
}

@MainActor
public struct DesktopLauncherView: View {
    private enum Layout: String, CaseIterable {
        case applications = "Applications"
        case dock = "Dock"
    }

    @ObservedObject private var controller: DesktopFeaturesController
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @ViewState private var query = ""
    @ViewState private var layout: Layout = .applications
    @ViewState private var selection: UUID?
    @ViewState private var addingWebsite = false
    @StateObject private var searcher = SpotlightSearcher()
    @ViewState private var spotlightSelection: String?
    /// Showing the assistant's conversation instead of search results.
    @ViewState private var assistantActive = false

    public init(controller: DesktopFeaturesController) {
        self.controller = controller
    }

    private var palette: DesktopFeaturesPalette {
        controller.palette ?? .standard(dark: colorScheme == .dark)
    }

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [LauncherItem] {
        let applications = controller.applications.filter {
            (layout == .applications || $0.favorite) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }.sorted {
            if $0.favorite != $1.favorite { return $0.favorite }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        // Searching covers every shortcut, including those hidden in the active work mode.
        let shortcuts = layout == .dock ? [] :
            (search.isEmpty ? controller.visibleShortcuts : controller.shortcuts.filter { $0.matches(search) })
        var extras: [LauncherItem] = []
        if layout == .applications {
            if let reminder = QuickReminder.parse(search) { return [.reminder(reminder)] }
            if search.isEmpty, controller.agendaVisible,
               let lesson = controller.agendaSnapshot.joinableEvent(at: Date()), let link = lesson.joinURL {
                extras.append(.join(lesson, link))
            }
            extras += StudentFolders.search(search, in: Array(controller.studentFolders.keys))
                .compactMap { name in controller.studentFolders[name].map { .studentFolder(name, $0) } }
        }
        return extras + shortcuts.map(LauncherItem.shortcut) + applications.map(LauncherItem.app)
    }

    /// Typing in the Applications layout searches like Spotlight; a "remind …" line stays a reminder.
    private var spotlightMode: Bool {
        !assistantActive && !search.isEmpty && layout == .applications && QuickReminder.parse(search) == nil
    }

    /// A line starting with ">" goes straight to the assistant.
    private var assistantRequest: String? {
        search.hasPrefix(">") ? String(search.dropFirst()).trimmingCharacters(in: .whitespaces) : nil
    }

    private var spotlightSections: [SpotlightSection] {
        guard spotlightMode else { return [] }
        let launcherItems = results
        let launcherPaths = Set(controller.applications.compactMap { $0.applicationURL()?.standardizedFileURL.path }
            + controller.shortcuts.filter { $0.kind != .website }.map(\.location))
        var files = searcher.hits.filter { !launcherPaths.contains($0.url.standardizedFileURL.path) }

        // Top Hit: the best-scoring launcher item or file, as Spotlight picks one.
        let launcherScores = launcherItems.map { item -> (LauncherItem, Double) in
            if case .app = item {
                return (item, SpotlightRanking.score(name: item.name, query: search, lastUsed: Date(), isApplication: true))
            }
            return (item, SpotlightRanking.score(name: item.name, query: search, lastUsed: nil, isApplication: false))
        }
        let bestLauncher = launcherScores.max { $0.1 < $1.1 }
        var topHit: SearchRow?
        var remainingLauncher = launcherItems
        if let bestLauncher, bestLauncher.1 >= (files.first?.score ?? 0) {
            topHit = .launcher(bestLauncher.0)
            remainingLauncher.removeAll { $0.id == bestLauncher.0.id }
        } else if let first = files.first {
            topHit = .file(first)
            files.removeFirst()
        }

        var sections: [SpotlightSection] = []
        // A request that reads like a sentence puts the assistant first; otherwise it follows the Top Hit.
        let request = assistantRequest ?? search
        let ask = SpotlightSection(title: "A-Worthy Assistant", rows: [.ask(request)])
        let sentence = assistantRequest != nil || search.split(separator: " ").count >= 4
        if sentence { sections.append(ask) }
        if let topHit, assistantRequest == nil { sections.append(SpotlightSection(title: "Top Hit", rows: [topHit])) }
        if !sentence { sections.append(ask) }
        if let value = SpotlightCalculator.evaluate(search) {
            sections.append(SpotlightSection(title: "Calculator", rows: [.calculation(search, SpotlightCalculator.format(value))]))
        }
        if let address = SpotlightWeb.address(in: search) {
            sections.append(SpotlightSection(title: "Website", rows: [.web(address.absoluteString, address)]))
        }
        if !remainingLauncher.isEmpty {
            sections.append(SpotlightSection(title: "A-Worthy Launcher", rows: remainingLauncher.map(SearchRow.launcher)))
        }
        for category in SpotlightCategory.allCases {
            let rows = files.filter { $0.category == category }.prefix(category == .applications ? 8 : 5)
            if !rows.isEmpty { sections.append(SpotlightSection(title: category.title, rows: rows.map(SearchRow.file))) }
        }
        if let definition = searcher.definition {
            sections.append(SpotlightSection(title: "Definition", rows: [.definition(definition.word, definition.text)]))
        }
        if let web = SpotlightWeb.searchURL(for: search) {
            sections.append(SpotlightSection(title: "Search the Web", rows: [.web("Search the web for “\(search)”", web)]))
        }
        return sections
    }

    private var spotlightRows: [SearchRow] { spotlightSections.flatMap(\.rows) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Launcher")
                    .font(featureFont(size: 27, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                modeMenu
                addMenu
            }
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .accessibilityHidden(true)
                TextField(assistantActive ? "Ask a follow-up, or press Esc to go back to search"
                          : "Search apps, files, maths and the web, or ask the assistant to do something", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        // ⌘Return shows the selected file in Finder, as in Spotlight.
                        guard press.modifiers.contains(.command), spotlightMode,
                              let url = selectedSpotlightRow?.fileURL else { return .ignored }
                        controller.revealInFinder(url)
                        return .handled
                    }
                    .onSubmit {
                        if assistantActive {
                            controller.assistant.send(search)
                            query = ""
                        } else if spotlightMode {
                            openSpotlightSelection()
                        } else {
                            launchSelection()
                        }
                    }
                    .onKeyPress(.downArrow) { spotlightMode ? moveSpotlightSelection(by: 1) : moveSelection(by: 1) }
                    .onKeyPress(.upArrow) { spotlightMode ? moveSpotlightSelection(by: -1) : moveSelection(by: -1) }
                if searcher.searching { ProgressView().controlSize(.small) }
            }
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(searchFocused ? palette.focus : palette.fieldOutline, lineWidth: 2)
                    .allowsHitTesting(false)
            }

            Picker("Launcher layout", selection: $layout) {
                ForEach(Layout.allCases, id: \.self) { layout in
                    Text(layout.rawValue).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if assistantActive {
                AssistantPanel(session: controller.assistant, palette: palette,
                               keySaved: controller.assistantKeySaved, openSettings: controller.onOpenManager)
            } else if spotlightMode {
                spotlightResults
            } else if results.isEmpty {
                emptyState
            } else {
                resultGrid
            }

            if let error = controller.lastError {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(error)
                        .font(featureFont(size: 13))
                        .foregroundStyle(palette.focus)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button("Dismiss", systemImage: "xmark", action: controller.clearError)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
            }
        }
        .font(featureFont(size: 13))
        .padding(21)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color(nsColor: palette.foreground))
        .background(Color(nsColor: palette.surface))
        .tint(Color(nsColor: palette.accent))
        .preferredColorScheme(controller.palette.map { $0.dark ? .dark : .light })
        .onAppear {
            query = ""
            searchFocused = true
        }
        .onExitCommand {
            if assistantActive {
                assistantActive = false
                query = ""
            } else {
                controller.hideLauncher()
            }
        }
        .onChange(of: query) { searcher.search(spotlightMode ? search : "") }
        .onChange(of: layout) { searcher.search(spotlightMode ? search : "") }
        .onChange(of: spotlightRows.map(\.id)) {
            if !spotlightRows.contains(where: { $0.id == spotlightSelection }) { spotlightSelection = spotlightRows.first?.id }
        }
        .onDisappear { searcher.stop() }
        .onChange(of: results.map(\.id), initial: true) {
            if !results.contains(where: { $0.id == selection }) {
                selection = results.first?.id
            }
        }
        .sheet(isPresented: $addingWebsite) {
            WebsiteShortcutForm(controller: controller, palette: palette, isPresented: $addingWebsite)
        }
    }

    private var selectedSpotlightRow: SearchRow? {
        spotlightRows.first { $0.id == spotlightSelection } ?? spotlightRows.first
    }

    private var spotlightResults: some View {
        GeometryReader { proxy in
            HStack(spacing: 12) {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2, pinnedViews: []) {
                            ForEach(spotlightSections) { section in
                                Text(section.title)
                                    .font(featureFont(size: 11, weight: .heavy))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 8)
                                    .padding(.leading, 8)
                                ForEach(section.rows) { row in
                                    spotlightRow(row).id(row.id)
                                }
                            }
                            if spotlightSections.count <= 1 && !searcher.searching {
                                Text("No files or apps match. Press Return to search the web.")
                                    .font(featureFont(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(8)
                            }
                        }
                        .padding(.bottom, 6)
                    }
                    .onChange(of: spotlightSelection) {
                        if let spotlightSelection { scroller.scrollTo(spotlightSelection) }
                    }
                }
                .frame(width: proxy.size.width > 620 ? proxy.size.width * 0.46 : proxy.size.width)
                if proxy.size.width > 620, let row = selectedSpotlightRow {
                    spotlightPreview(row)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.outline, lineWidth: 1) }
                }
            }
        }
    }

    private func spotlightRow(_ row: SearchRow) -> some View {
        let selected = row.id == (selectedSpotlightRow?.id)
        return Button {
            spotlightSelection = row.id
            open(row)
        } label: {
            HStack(spacing: 9) {
                Image(nsImage: icon(for: row))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(featureFont(size: 13, weight: .semibold)).lineLimit(1)
                    if let detail = row.detail {
                        Text(detail).font(featureFont(size: 11)).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Color.white : Color(nsColor: palette.foreground))
            .background(selected ? palette.focus : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func spotlightPreview(_ row: SearchRow) -> some View {
        switch row {
        case .calculation(let expression, let result):
            VStack(alignment: .leading, spacing: 8) {
                Text(expression + " =").font(featureFont(size: 15)).foregroundStyle(.secondary)
                Text(result).font(featureFont(size: 40, weight: .heavy)).textSelection(.enabled).minimumScaleFactor(0.4)
                Spacer()
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .definition(let word, let text):
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(word).font(featureFont(size: 24, weight: .heavy))
                    Text(text).font(featureFont(size: 13)).textSelection(.enabled)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .ask(let request):
            VStack(alignment: .leading, spacing: 10) {
                Label("A-Worthy Assistant", systemImage: "sparkles").font(featureFont(size: 15, weight: .heavy))
                    .foregroundStyle(palette.focus)
                Text("Press Return and the assistant will do this for you:").font(featureFont(size: 13)).foregroundStyle(.secondary)
                Text(request.isEmpty ? "…" : request).font(featureFont(size: 16, weight: .semibold))
                Text("It can find, open and file things, add reminders and events, switch modes and run your Shortcuts. You approve anything that changes something.")
                    .font(featureFont(size: 12)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .web(let title, let url):
            VStack(spacing: 10) {
                Image(systemName: "safari").font(.system(size: 44, weight: .light)).foregroundStyle(palette.focus)
                Text(title).font(featureFont(size: 14, weight: .semibold)).multilineTextAlignment(.center)
                Text(url.host ?? "").font(featureFont(size: 12)).foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if let url = row.fileURL {
                VStack(spacing: 0) {
                    QuickLookPreview(url: url).id(url)
                    Text(url.deletingLastPathComponent().path.replacingOccurrences(of: URL.homeDirectory.path, with: "~"))
                        .font(featureFont(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .padding(8)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image(nsImage: icon(for: row)).resizable().scaledToFit().frame(width: 96, height: 96)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func icon(for row: SearchRow) -> NSImage {
        switch row {
        case .launcher(let item):
            return switch item {
            case .app(let entry): controller.icon(for: entry)
            case .shortcut(let shortcut): controller.icon(for: shortcut)
            case .reminder: NSImage(systemSymbolName: "checklist", accessibilityDescription: nil) ?? NSImage()
            case .join: NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil) ?? NSImage()
            case .studentFolder(_, let url): NSWorkspace.shared.icon(forFile: url.path)
            }
        case .file(let hit): return NSWorkspace.shared.icon(forFile: hit.url.path)
        case .calculation: return NSImage(systemSymbolName: "equal.square.fill", accessibilityDescription: nil) ?? NSImage()
        case .definition: return NSImage(systemSymbolName: "character.book.closed.fill", accessibilityDescription: nil) ?? NSImage()
        case .web: return NSImage(systemSymbolName: "safari.fill", accessibilityDescription: nil) ?? NSImage()
        case .ask: return NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil) ?? NSImage()
        }
    }

    private func open(_ row: SearchRow) {
        switch row {
        case .launcher(let item): open(item)
        case .file(let hit): controller.openSearchResult(hit.url)
        case .calculation(_, let result):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result, forType: .string)
            controller.hideLauncher()
        case .definition(let word, _):
            var parts = URLComponents()
            parts.scheme = "dict"
            parts.host = word
            if let url = parts.url { controller.openSearchResult(url) }
        case .web(_, let url): controller.openSearchResult(url)
        case .ask(let request):
            assistantActive = true
            query = ""
            controller.assistant.send(request)
        }
    }

    private func openSpotlightSelection() {
        if let row = selectedSpotlightRow { open(row) }
    }

    private func moveSpotlightSelection(by direction: Int) -> KeyPress.Result {
        let rows = spotlightRows
        guard !rows.isEmpty else { return .ignored }
        let index = rows.firstIndex(where: { $0.id == selectedSpotlightRow?.id }) ?? 0
        spotlightSelection = rows[min(max(0, index + direction), rows.count - 1)].id
        return .handled
    }

    private var modeMenu: some View {
        Menu {
            ForEach(controller.modes) { mode in
                Button {
                    controller.activateMode(mode.id)
                } label: {
                    Label(mode.name, systemImage: controller.activeMode?.id == mode.id ? "checkmark" : mode.symbol)
                }
            }
            if let active = controller.activeMode {
                Divider()
                Button("Save Current Favourites to “\(active.name)”") { controller.updateMode(active.id) }
                Picker("Appearance in “\(active.name)”", selection: Binding(
                    get: { active.appearance },
                    set: { controller.setModeAppearance($0, for: active.id) }
                )) {
                    ForEach(ModeAppearance.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Button("Leave “\(active.name)”", action: controller.clearActiveMode)
            }
        } label: {
            Label(controller.activeMode?.name ?? "Work mode",
                  systemImage: controller.activeMode?.symbol ?? "rectangle.stack")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch the launcher favourites and appearance for Teaching, Marking or Personal use")
    }

    private var addMenu: some View {
        Menu {
            Button("Applications…", systemImage: "app", action: controller.chooseApplications)
            Button("Folders…", systemImage: "folder") { controller.chooseShortcut(kind: .folder) }
            Button("Documents…", systemImage: "doc.text") { controller.chooseShortcut(kind: .document) }
            Button("Website…", systemImage: "globe") { addingWebsite = true }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .fixedSize()
    }

    private var emptyState: some View {
        let message = if !search.isEmpty {
            "Nothing matches your search."
        } else if layout == .dock {
            "Star an application to place it in your Dock layout."
        } else {
            "Add the applications, folders, documents and websites you open most."
        }
        return Text(message)
            .font(featureFont(size: 15))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
    }

    private var resultGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: layout == .dock ? 126 : 325), spacing: 10)],
                    alignment: .leading, spacing: 10
                ) {
                    ForEach(results) { item in
                        tile(item)
                            .id(item.id)
                    }
                }
                .padding(.trailing, 3)
                .padding(.bottom, 4)
            }
            .onChange(of: selection) {
                if let selection {
                    proxy.scrollTo(selection)
                }
            }
        }
    }

    private func tile(_ item: LauncherItem) -> some View {
        let dock = layout == .dock
        let outline = item.id == selection ? palette.focus : palette.outline
        return Group {
            if dock {
                VStack(spacing: 4) {
                    launchButton(item, dock: true)
                    controls(item)
                }
            } else {
                HStack(spacing: 4) {
                    launchButton(item, dock: false)
                    controls(item)
                }
            }
        }
        .padding(8)
        .background(Color(nsColor: palette.surface), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(outline, lineWidth: 2)
                .allowsHitTesting(false)
        }
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(palette.shadow)
                .offset(y: 3)
        }
    }

    private func launchButton(_ item: LauncherItem, dock: Bool) -> some View {
        let image: NSImage = switch item {
        case .app(let entry): controller.icon(for: entry)
        case .shortcut(let shortcut): controller.icon(for: shortcut)
        case .reminder: NSImage(systemSymbolName: "checklist", accessibilityDescription: nil) ?? NSImage()
        case .join: NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil) ?? NSImage()
        case .studentFolder(_, let url): NSWorkspace.shared.icon(forFile: url.path)
        }
        return Button {
            selection = item.id
            open(item)
        } label: {
            let stack = dock ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 9))
            stack {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: dock ? 42 : 25, height: dock ? 42 : 25)
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(featureFont(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: dock ? .center : .leading)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isAction ? item.name : "Open \(item.name)")
        .help(item.isAction ? item.name : "Open \(item.name)")
    }

    @ViewBuilder
    private func controls(_ item: LauncherItem) -> some View {
        switch item {
        case .app(let entry): applicationControls(entry)
        case .shortcut(let shortcut): shortcutControls(shortcut)
        case .reminder, .join, .studentFolder: EmptyView()
        }
    }

    private func applicationControls(_ entry: LauncherEntry) -> some View {
        HStack(spacing: 5) {
            Button {
                controller.toggleFavorite(entry)
            } label: {
                Image(systemName: entry.favorite ? "star.fill" : "star")
                    .foregroundStyle(entry.favorite ? palette.focus : Color(nsColor: palette.foreground))
            }
            .buttonStyle(.plain)
            .help(entry.favorite ? "Remove from Dock layout" : "Add to Dock layout")
            .accessibilityLabel(entry.favorite ? "Remove \(entry.name) from Dock layout" : "Add \(entry.name) to Dock layout")

            Menu {
                Button("Choose Launcher Icon…") { controller.chooseIcon(for: entry) }
                if controller.themeIcon != nil {
                    Button("Use Theme Icon") { controller.useThemeIcon(for: entry) }
                }
                Button("Use Original Icon") { controller.clearIcon(for: entry) }
                    .disabled(entry.icon == nil)
                Divider()
                Button("Remove from Launcher", role: .destructive) { controller.remove(entry) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Options for \(entry.name)")
            .accessibilityLabel("Options for \(entry.name)")
        }
    }

    private func shortcutControls(_ shortcut: LauncherShortcut) -> some View {
        Menu {
            Section("Show in work mode") {
                ForEach(controller.modes) { mode in
                    Toggle(mode.name, isOn: Binding(
                        get: { controller.isShortcut(shortcut, visibleIn: mode) },
                        set: { controller.setShortcut(shortcut, visible: $0, inMode: mode.id) }
                    ))
                }
            }
            Divider()
            Button("Remove from Launcher", role: .destructive) { controller.removeShortcut(shortcut) }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Options for \(shortcut.name)")
        .accessibilityLabel("Options for \(shortcut.name)")
    }

    private func open(_ item: LauncherItem) {
        switch item {
        case .app(let entry): controller.launch(entry)
        case .shortcut(let shortcut): controller.open(shortcut)
        case .reminder(let reminder):
            controller.addQuickReminder(reminder)
            if controller.lastError == nil { query = "" }
        case .join(_, let link): controller.openLessonTarget(link)
        case .studentFolder(_, let url): controller.openLessonTarget(url)
        }
    }

    private func launchSelection() {
        guard let item = results.first(where: { $0.id == selection }) else { return }
        open(item)
    }

    private func moveSelection(by direction: Int) -> KeyPress.Result {
        let items = results
        guard !items.isEmpty else { return .ignored }
        let index = items.firstIndex(where: { $0.id == selection }) ?? (direction > 0 ? -1 : items.count)
        selection = items[min(max(0, index + direction), items.count - 1)].id
        return .handled
    }
}

@MainActor
private struct WebsiteShortcutForm: View {
    @ObservedObject var controller: DesktopFeaturesController
    let palette: DesktopFeaturesPalette
    @Binding var isPresented: Bool
    @ViewState private var name = ""
    @ViewState private var address = ""
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a website").font(featureFont(size: 18, weight: .black))
            TextField("Address, for example lms.school.edu.sg", text: $address)
            TextField("Name (optional)", text: $name)
            if let error {
                Text(error).foregroundStyle(palette.focus).font(featureFont(size: 12))
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    do {
                        try controller.addWebsite(name: name, address: address)
                        isPresented = false
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(featureFont(size: 13))
        .padding(20)
        .frame(width: 380)
    }
}

@MainActor
struct StatusPanel: View {
    @ObservedObject var controller: DesktopFeaturesController
    var openManager: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = controller.palette ?? .standard(dark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 11) {
            Text("A-Worthy Desktop")
                .font(featureFont(size: 18, weight: .black))
                .accessibilityAddTraits(.isHeader)
            Button("Open Theme Manager", systemImage: "swatchpalette", action: openManager)
            Button("Open Launcher", systemImage: "square.grid.2x2", action: controller.showLauncher)
            Button(controller.topBarVisible ? "Hide A-Worthy top bar" : "Show A-Worthy top bar",
                   systemImage: "menubar.rectangle") { controller.setTopBarVisible(!controller.topBarVisible) }
            if controller.watermarkAvailable {
                Button(controller.watermarkVisible ? "Hide desktop logo" : "Show desktop logo",
                       systemImage: "rectangle.center.inset.filled") {
                    controller.setWatermarkVisible(!controller.watermarkVisible)
                }
            }
            if controller.mascotAvailable {
                Button(
                    controller.mascotVisible ? "Hide Baby A-Worthling" : "Show Baby A-Worthling",
                    systemImage: "sparkles"
                ) { controller.setMascotVisible(!controller.mascotVisible) }
            }
            if controller.agendaVisible {
                Divider()
                StatusAgenda(agenda: controller.agenda, palette: palette, actions: controller.lessonActions)
            }
            Divider()
            Button("Quit A-Worthy Desktop", systemImage: "power") { NSApp.terminate(nil) }
            if let error = controller.lastError {
                Text(error)
                    .font(featureFont(size: 12))
                    .foregroundStyle(palette.focus)
            }
        }
        .buttonStyle(.plain)
        .font(featureFont(size: 13))
        .padding(17)
        .frame(width: 245, alignment: .leading)
        .foregroundStyle(Color(nsColor: palette.foreground))
        .background(Color(nsColor: palette.surface))
        .preferredColorScheme(controller.palette.map { $0.dark ? .dark : .light })
    }
}

@MainActor
private struct StatusAgenda: View {
    @ObservedObject var agenda: AgendaProvider
    let palette: DesktopFeaturesPalette
    let actions: LessonActions

    var body: some View {
        TimelineView(.everyMinute) { entry in
            TodayList(agenda: agenda.snapshot, date: entry.date, palette: palette, inset: 0, width: nil, actions: actions)
        }
    }
}

@MainActor
private func featureFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
    for name in ["Nunito", "Nunito-Regular"] where NSFont(name: name, size: size) != nil {
        return .custom(name, size: size).weight(weight)
    }
    return .system(size: size, weight: weight, design: .rounded)
}
