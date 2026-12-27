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
    /// Files the screenshots on the desktop away; the number is how many there are.
    case tidyDesktop(Int)

    private static let reminderID = UUID(uuidString: "6A0F1E2C-0004-4A57-9C1D-00000000B001")!
    private static let joinID = UUID(uuidString: "6A0F1E2C-0004-4A57-9C1D-00000000B002")!
    private static let tidyID = UUID(uuidString: "6A0F1E2C-0004-4A57-9C1D-00000000B003")!

    var id: UUID {
        switch self {
        case .app(let entry): entry.id
        case .shortcut(let shortcut): shortcut.id
        case .reminder: Self.reminderID
        case .join: Self.joinID
        case .tidyDesktop: Self.tidyID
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
        case .tidyDesktop(let count): "Tidy desktop: file \(count) screenshot\(count == 1 ? "" : "s") away"
        }
    }
}

/// One row in the Spotlight-style results.
enum SearchRow: Identifiable {
    case command(DesktopCommand)
    case launcher(LauncherItem)
    case file(SpotlightHit)
    case calculation(String, String)
    case definition(String, String)
    case web(String, URL)

    var id: String {
        switch self {
        case .command(let command): "action:" + command.title
        case .launcher(let item): "launcher:" + item.id.uuidString
        case .file(let hit): "file:" + hit.id
        case .calculation: "calculation"
        case .definition: "definition"
        case .web(_, let url): "web:" + url.absoluteString
        }
    }

    var title: String {
        switch self {
        case .command(let command): command.title
        case .launcher(let item): item.name
        case .file(let hit): hit.name
        case .calculation(_, let result): "= " + result
        case .definition(let word, _): word
        case .web(let title, _): title
        }
    }

    var detail: String? {
        switch self {
        case .command(let command): command.detail
        case .file(let hit):
            hit.url.deletingLastPathComponent().path.replacingOccurrences(of: URL.homeDirectory.path, with: "~")
        case .calculation: "Press Return to copy"
        case .definition(_, let text): text.components(separatedBy: .newlines).first
        case .web(_, let url): url.host
        case .launcher(let item):
            switch item {
            case .app: "Application in your launcher"
            case .shortcut(let shortcut): shortcut.kind == .website ? shortcut.location : "Launcher shortcut"
            case .studentFolder: "Student folder"
            case .join: "Open the lesson link"
            case .reminder: "Add to Reminders"
            case .tidyDesktop: "Moves them to Pictures › Screenshots, by month"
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
        case .reminder, .join, .tidyDesktop: true
        default: false
        }
    }
}

/// Sizes of the Spotlight-style launcher panel.
enum LauncherMetrics {
    static let width: CGFloat = 820
    static let cornerRadius: CGFloat = 20
    static let searchBarHeight: CGFloat = 84
    static let footerHeight: CGFloat = 30
    static let resultsHeight: CGFloat = 400
    static let emptyHeight: CGFloat = 130
    static let gridMaxHeight: CGFloat = 330
    static let tileWidth: CGFloat = 98
    static let tileHeight: CGFloat = 104
}

@MainActor
public struct DesktopLauncherView: View {
    @ObservedObject private var controller: DesktopFeaturesController
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @ViewState private var query = ""
    @ViewState private var selection: UUID?
    @ViewState private var addingWebsite = false
    @ViewState private var quickTool: QuickTool?
    @ViewState private var noteDesktop: Int?
    @StateObject private var searcher = SpotlightSearcher()
    @ViewState private var spotlightSelection: String?

    public init(controller: DesktopFeaturesController) {
        self.controller = controller
    }

    private var palette: DesktopFeaturesPalette {
        controller.palette ?? .standard(dark: colorScheme == .dark)
    }

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var actions: [DesktopCommand] {
        guard !search.isEmpty, controller.liveControls else { return [] }
        let projects = DesktopPrivacy.active ? [] : DesktopProjects.names
        if search.hasPrefix(">") || search.lowercased() == "commands" {
            let term = search.hasPrefix(">") ? String(search.dropFirst()).trimmingCharacters(in: .whitespaces) : ""
            let samples = DesktopCommand.examples + projects.map { "resume " + $0 }
            return samples.compactMap { text in
                guard let action = DesktopCommand.parse(text, projects: projects),
                      term.isEmpty || text.localizedStandardContains(term) || action.title.localizedStandardContains(term)
                      else { return nil }
                return action
            }
        }
        return DesktopCommand.parse(search, projects: projects).map { [$0] } ?? []
    }
    private var commandMode: Bool {
        controller.liveControls && (search.hasPrefix(">") || search.lowercased() == "commands" || !actions.isEmpty)
    }

    private var results: [LauncherItem] {
        let applications = controller.applications.filter {
            (search.isEmpty || $0.name.localizedStandardContains(search))
        }.sorted {
            if $0.favorite != $1.favorite { return $0.favorite }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        // Searching covers every shortcut, including those hidden in the active work mode.
        let shortcuts =
            (search.isEmpty ? controller.visibleShortcuts : controller.shortcuts.filter { $0.matches(search) })
        var extras: [LauncherItem] = []
        do {
            if let reminder = QuickReminder.parse(search) { return [.reminder(reminder)] }
            if search.isEmpty, controller.agendaVisible,
               let lesson = controller.agendaSnapshot.joinableEvent(at: Date()), let link = lesson.joinURL {
                var entry = lesson
                if DesktopPrivacy.active { entry.title = "lesson" }
                extras.append(.join(entry, link))
            }
            if DesktopPrivacy.active { return extras + applications.map(LauncherItem.app) }
            // "tidy" offers to file the desktop's screenshots away.
            if search.count >= 3, "tidy desktop".hasPrefix(search.lowercased()) || search.lowercased().hasPrefix("tidy") {
                let count = controller.desktopCaptureCount()
                if count > 0 { extras.append(.tidyDesktop(count)) }
            }
            extras += StudentFolders.search(search, in: Array(controller.studentFolders.keys))
                .compactMap { name in controller.studentFolders[name].map { .studentFolder(name, $0) } }
        }
        return extras + shortcuts.map(LauncherItem.shortcut) + applications.map(LauncherItem.app)
    }

    private func startSearch() {
        let request = QuickTool.request
        QuickTool.request = nil
        showTool(request)
    }

    private func showTool(_ tool: QuickTool?) {
        query = ""
        searcher.stop()
        quickTool = controller.liveControls && !DesktopPrivacy.active ? tool : nil
        if quickTool == .notes {
            noteDesktop = DesktopSpaceObserver.currentDesktop()
        }
        DispatchQueue.main.async { searchFocused = quickTool == nil }
    }

    /// Typing searches like Spotlight; a "remind …" line stays a reminder.
    private var spotlightMode: Bool {
        !search.isEmpty && !commandMode && QuickReminder.parse(search) == nil
    }

    private var spotlightSections: [SpotlightSection] {
        guard spotlightMode else { return [] }
        let launcherItems = results
        let launcherPaths = Set(controller.applications.compactMap { $0.applicationURL()?.standardizedFileURL.path }
            + controller.shortcuts.filter { $0.kind != .website }.map(\.location))
        var files = searcher.hits.filter { (!DesktopPrivacy.active || $0.category == .applications) && !launcherPaths.contains($0.url.standardizedFileURL.path) }

        // Top Hit: the best-scoring launcher item or file, as Spotlight picks one.
        let launcherScores = launcherItems.map { item -> (LauncherItem, Double) in
            let learned = controller.learnedSearches.boost(query: search, resultID: SearchRow.launcher(item).id)
            if case .app = item {
                return (item, learned + SpotlightRanking.score(name: item.name, query: search, lastUsed: Date(), isApplication: true))
            }
            let lesson: Double = if case .studentFolder(_, let url) = item, url.path == controller.lessonFolder?.path { 1.5 } else { 0 }
            // A command such as "tidy" outranks files that only share its name.
            let action: Double = item.isAction ? 2 : 0
            return (item, learned + lesson + action + SpotlightRanking.score(name: item.name, query: search, lastUsed: nil, isApplication: false))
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
        if let topHit { sections.append(SpotlightSection(title: "Top Hit", rows: [topHit])) }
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

    private var spotlightRows: [SearchRow] { listSections.flatMap(\.rows) }

    /// Rows shown while typing: Spotlight results, or the reminder a "remind …" line will add.
    private var listSections: [SpotlightSection] {
        if commandMode {
            return [SpotlightSection(title: actions.isEmpty ? "No matching command" : "Commands", rows: actions.map(SearchRow.command))]
        }
        if spotlightMode { return spotlightSections }
        guard !search.isEmpty, !results.isEmpty else { return [] }
        return [SpotlightSection(title: "Reminder", rows: results.map(SearchRow.launcher))]
    }

    private var searching: Bool { !search.isEmpty }

    /// The panel is short while empty and grows downward as results arrive, as Spotlight does.
    private var contentHeight: CGFloat {
        if quickTool != nil || searching { return LauncherMetrics.resultsHeight }
        if results.isEmpty { return LauncherMetrics.emptyHeight }
        let columns = max(1, Int((LauncherMetrics.width - 28) / LauncherMetrics.tileWidth))
        let rows = (results.count + columns - 1) / columns
        return min(LauncherMetrics.gridMaxHeight, CGFloat(rows) * LauncherMetrics.tileHeight + 44)
    }

    private var panelHeight: CGFloat {
        LauncherMetrics.searchBarHeight + 1 + contentHeight + LauncherMetrics.footerHeight
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let tool = quickTool {
                HStack(spacing: 16) {
                    Button("Back to search", systemImage: "chevron.left", action: { showTool(nil) })
                        .labelStyle(.iconOnly).buttonStyle(.plain).help("Back to search")
                    Label(tool.rawValue, systemImage: tool.symbol)
                        .font(TopBarTypography.font(22, weight: 900))
                    Spacer()
                    quickButtons
                }
                .padding(.horizontal, 24)
                .frame(height: LauncherMetrics.searchBarHeight)
            } else { searchBar }
            Rectangle().fill(palette.outline.opacity(palette.dark ? 0.5 : 0.18)).frame(height: 1)
            Group {
                if let tool = quickTool {
                    if !DesktopPrivacy.active {
                        if tool == .clips {
                            QuickClipsView(dismiss: controller.hideLauncher)
                        } else if let number = noteDesktop, (1...3).contains(number) {
                            QuickNotesView(desktop: number).id(number)
                        } else {
                            VStack(spacing: 12) {
                                Text("Choose a desktop for your note")
                                ForEach(1...3, id: \.self) { number in
                                    Button(DockWorkspace.automatic(desktop: number).rawValue) { noteDesktop = number }
                                }
                            }
                        }
                    }
                } else if searching {
                    spotlightResults
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                        .padding(.bottom, 10)
                } else if results.isEmpty {
                    emptyState
                } else {
                    itemGrid
                }
            }
            .frame(height: contentHeight)
            if quickTool == nil { footer }
            else {
                hint("esc", "Back to search").frame(height: LauncherMetrics.footerHeight)
            }
        }
        .font(featureFont(size: 13))
        .frame(width: LauncherMetrics.width, height: panelHeight)
        .foregroundStyle(Color(nsColor: palette.foreground))
        .background(Color(nsColor: palette.surface).opacity(palette.dark ? 0.97 : 0.98),
                    in: RoundedRectangle(cornerRadius: LauncherMetrics.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: LauncherMetrics.cornerRadius, style: .continuous)
                .strokeBorder(palette.outline.opacity(palette.dark ? 0.7 : 0.35), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: LauncherMetrics.cornerRadius, style: .continuous))
        .tint(Color(nsColor: palette.accent))
        .preferredColorScheme(controller.palette.map { $0.dark ? .dark : .light })
        .onReceive(NotificationCenter.default.publisher(for: .desktopPrivacyChanged)) { _ in
            quickTool = nil
            searcher.stop()
            query = ""
            spotlightSelection = nil
        }
        // Each time the launcher opens, by shortcut or menu, it starts on an empty Spotlight search bar.
        .onChange(of: controller.launcherOpenCount, initial: true) {
            if controller.launcherOpenCount > 0 || !controller.liveControls { startSearch() }
        }
        .onChange(of: panelHeight, initial: true) { controller.fitLauncher(height: panelHeight) }
        .onExitCommand {
            // Escape clears the search first, then closes, as in Spotlight.
            if quickTool != nil { showTool(nil) }
            else if query.isEmpty { controller.hideLauncher() } else { query = "" }
        }
        .onChange(of: query) {
            // A new search highlights its Top Hit until the arrow keys pick another row.
            spotlightSelection = nil
            searcher.search(spotlightMode ? search : "", context: controller.searchContext)
        }
        .onChange(of: listSections.flatMap(\.rows).map(\.id)) {
            if let spotlightSelection, !spotlightRows.contains(where: { $0.id == spotlightSelection }) {
                self.spotlightSelection = nil
            }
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

    @ViewBuilder private var quickButtons: some View {
        if controller.liveControls && !DesktopPrivacy.active {
            ForEach(QuickTool.allCases) { tool in
                Button(tool.rawValue, systemImage: tool.symbol) { showTool(tool) }
                    .font(.title2).buttonStyle(.plain).labelStyle(.iconOnly)
                    .foregroundStyle(quickTool == tool ? palette.focus : Color(nsColor: palette.foreground))
                    .disabled(quickTool == tool)
                    .help(tool.rawValue)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            AWorthyIcon(kind: .search, dark: palette.dark)
                .frame(width: 36, height: 36)
            TextField("A-Worthy Search", text: $query)
                .textFieldStyle(.plain)
                .font(featureFont(size: 32, weight: .medium))
                .focused($searchFocused)
                .accessibilityHint("Search apps, files, maths, words and the web, or type “remind …”")
                .onKeyPress(keys: [.return], phases: .down) { press in
                    // ⌘Return shows the selected file in Finder, as in Spotlight.
                    guard press.modifiers.contains(.command), let url = selectedSpotlightRow?.fileURL else { return .ignored }
                    controller.revealInFinder(url)
                    return .handled
                }
                .onSubmit { searching ? openSpotlightSelection() : launchSelection() }
                .onKeyPress(.downArrow) { searching ? moveSpotlightSelection(by: 1) : moveSelection(by: gridColumns) }
                .onKeyPress(.upArrow) { searching ? moveSpotlightSelection(by: -1) : moveSelection(by: -gridColumns) }
                .onKeyPress(.rightArrow) { searching ? .ignored : moveSelection(by: 1) }
                .onKeyPress(.leftArrow) { searching ? .ignored : moveSelection(by: -1) }
            if searcher.searching { ProgressView().controlSize(.small) }
            if controller.liveControls {
                Button {
                    query = ">"
                    searchFocused = true
                } label: { Image(systemName: "command.square").font(.title2) }
                .buttonStyle(.plain).help("Browse commands · type >")
                .accessibilityLabel("Browse commands")
            }
            quickButtons
            modeMenu
            addMenu
        }
        .padding(.horizontal, 24)
        .frame(height: LauncherMetrics.searchBarHeight)
    }

    private var gridColumns: Int { max(1, Int((LauncherMetrics.width - 28) / LauncherMetrics.tileWidth)) }

    private var footer: some View {
        HStack(spacing: 14) {
            if controller.lastError == nil, let notice = controller.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(palette.focus)
                    .lineLimit(1)
                Spacer(minLength: 4)
            } else if let error = controller.lastError {
                Text(error)
                    .foregroundStyle(palette.focus)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button("Dismiss", systemImage: "xmark", action: controller.clearError)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
            } else {
                if let mode = controller.activeMode {
                    Label(mode.name, systemImage: mode.symbol).foregroundStyle(palette.focus)
                }
                Spacer(minLength: 4)
                hint("↩", searching ? "Open" : "Launch")
                if searching { hint("⌘↩", "Show in Finder") } else { hint("Right-click", "Options") }
                hint("esc", searching ? "Clear" : "Close")
            }
        }
        .font(featureFont(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: LauncherMetrics.footerHeight)
        .background(palette.outline.opacity(palette.dark ? 0.12 : 0.05))
    }

    private func hint(_ key: String, _ action: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(palette.outline.opacity(palette.dark ? 0.3 : 0.12), in: RoundedRectangle(cornerRadius: 4))
            Text(action)
        }
        .accessibilityElement(children: .combine)
    }

    private var selectedSpotlightRow: SearchRow? {
        spotlightRows.first { $0.id == spotlightSelection } ?? spotlightRows.first
    }

    private var spotlightResults: some View {
        GeometryReader { proxy in
            HStack(spacing: 12) {
                ScrollViewReader { scroller in
                    ScrollView {
                        // A plain stack: rows move between sections while results stream in, and a lazy
                        // stack can keep a moved row's old highlight. There are at most about 40 rows.
                        let selectedID = selectedSpotlightRow?.id
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(listSections) { section in
                                Text(section.title)
                                    .font(featureFont(size: 11, weight: .heavy))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 8)
                                    .padding(.leading, 8)
                                ForEach(section.rows) { row in
                                    spotlightRow(row, selected: row.id == selectedID).id(row.id)
                                }
                            }
                            if spotlightMode && spotlightSections.count <= 1 && !searcher.searching {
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

    private func spotlightRow(_ row: SearchRow, selected: Bool) -> some View {
        Button {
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
        case .command(let command):
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "command.square").font(.largeTitle).foregroundStyle(palette.focus)
                Text(command.title).font(featureFont(size: 20, weight: .heavy))
                Text(command.detail).font(featureFont(size: 14))
                if DesktopPrivacy.active && command.needsFiles {
                    Text("Turn off classroom privacy to browse files.").foregroundStyle(palette.focus)
                }
                Spacer()
                Label("Press Return to run", systemImage: "return").foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
        case .web(let title, let url):
            VStack(spacing: 10) {
                Image(systemName: "safari").font(.system(size: 44, weight: .light)).foregroundStyle(palette.focus)
                Text(title).font(featureFont(size: 14, weight: .semibold)).multilineTextAlignment(.center)
                Text(url.host ?? "").font(featureFont(size: 12)).foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if let url = row.fileURL, !DesktopPrivacy.active {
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
            case .tidyDesktop: NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil) ?? NSImage()
            }
        case .command: return NSImage(systemSymbolName: "command.square", accessibilityDescription: nil) ?? NSImage()
        case .file(let hit): return NSWorkspace.shared.icon(forFile: hit.url.path)
        case .calculation: return NSImage(systemSymbolName: "equal.square.fill", accessibilityDescription: nil) ?? NSImage()
        case .definition: return NSImage(systemSymbolName: "character.book.closed.fill", accessibilityDescription: nil) ?? NSImage()
        case .web: return NSImage(systemSymbolName: "safari.fill", accessibilityDescription: nil) ?? NSImage()
        }
    }

    private func open(_ row: SearchRow) {
        if !commandMode && !DesktopPrivacy.active { controller.recordSearchChoice(query: search, resultID: row.id) }
        switch row {
        case .command(let action): controller.execute(action)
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
            Image(systemName: controller.activeMode?.symbol ?? "rectangle.stack")
                .font(.system(size: 20, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(controller.activeMode.map { "Work mode: \($0.name)" } ?? "Work mode")
        .help("Switch the launcher favourites and appearance for Teaching, Marking or Personal use")
    }

    private var addMenu: some View {
        Menu {
            Button("Applications…", systemImage: "app", action: controller.chooseApplications)
            Button("Folders…", systemImage: "folder") { controller.chooseShortcut(kind: .folder) }
            Button("Documents…", systemImage: "doc.text") { controller.chooseShortcut(kind: .document) }
            Button("Website…", systemImage: "globe") { addingWebsite = true }
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(palette.focus)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add applications, folders, documents or websites to the launcher")
        .accessibilityLabel("Add to launcher")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("Add the applications, folders, documents and websites you open most.")
                .font(featureFont(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("Or just start typing to search your Mac.")
                .font(featureFont(size: 12))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    /// Everything in the launcher as icons, favourites first, like a Spotlight shelf.
    private var itemGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(controller.activeMode.map { "\($0.name) favourites and shortcuts" } ?? "Your launcher")
                        .font(featureFont(size: 11, weight: .heavy))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 6)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(LauncherMetrics.tileWidth), spacing: 0), count: gridColumns),
                              alignment: .leading, spacing: 0) {
                        ForEach(results) { item in
                            tile(item).id(item.id)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.automatic)
            .onChange(of: selection) {
                if let selection { proxy.scrollTo(selection) }
            }
        }
    }

    private func tile(_ item: LauncherItem) -> some View {
        let selected = item.id == selection
        return Button {
            selection = item.id
            open(item)
        } label: {
            VStack(spacing: 6) {
                Image(nsImage: image(for: item))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 46, height: 46)
                    .overlay(alignment: .topTrailing) {
                        if case .app(let entry) = item, entry.favorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.focus)
                                .padding(3)
                                .background(Color(nsColor: palette.surface), in: Circle())
                                .offset(x: 6, y: -4)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(featureFont(size: 12, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 32, alignment: .top)
            }
            .padding(.top, 10)
            .padding(.horizontal, 6)
            .frame(width: LauncherMetrics.tileWidth - 8, height: LauncherMetrics.tileHeight - 8)
            .background(selected ? palette.focus.opacity(palette.dark ? 0.28 : 0.13) : .clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? palette.focus : .clear, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: LauncherMetrics.tileWidth, height: LauncherMetrics.tileHeight)
        .contextMenu { options(for: item) }
        .accessibilityLabel(item.isAction ? item.name : "Open \(item.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.isAction ? item.name : "Open \(item.name). Right-click for options.")
    }

    private func image(for item: LauncherItem) -> NSImage {
        switch item {
        case .app(let entry): controller.icon(for: entry)
        case .shortcut(let shortcut): controller.icon(for: shortcut)
        case .reminder: NSImage(systemSymbolName: "checklist", accessibilityDescription: nil) ?? NSImage()
        case .join: NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil) ?? NSImage()
        case .studentFolder(_, let url): NSWorkspace.shared.icon(forFile: url.path)
        case .tidyDesktop: NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil) ?? NSImage()
        }
    }

    @ViewBuilder
    private func options(for item: LauncherItem) -> some View {
        switch item {
        case .app(let entry): applicationOptions(entry)
        case .shortcut(let shortcut): shortcutOptions(shortcut)
        case .reminder, .join, .studentFolder, .tidyDesktop: EmptyView()
        }
    }

    @ViewBuilder
    private func applicationOptions(_ entry: LauncherEntry) -> some View {
        Button(entry.favorite ? "Remove from Favourites" : "Add to Favourites",
               systemImage: entry.favorite ? "star.slash" : "star") { controller.toggleFavorite(entry) }
        Divider()
        Button("Choose Launcher Icon…") { controller.chooseIcon(for: entry) }
        if controller.themeIcon != nil {
            Button("Use Theme Icon") { controller.useThemeIcon(for: entry) }
        }
        Button("Use Original Icon") { controller.clearIcon(for: entry) }
            .disabled(entry.icon == nil)
        Divider()
        Button("Remove from Launcher", role: .destructive) { controller.remove(entry) }
    }

    @ViewBuilder
    private func shortcutOptions(_ shortcut: LauncherShortcut) -> some View {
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
        case .tidyDesktop:
            controller.tidyDesktop()
            query = ""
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
            ClassroomMenuItem()
            if controller.agendaVisible && !DesktopPrivacy.active {
                Divider()
                StatusAgenda(agenda: controller.agenda, palette: palette, actions: controller.lessonActions)
            }
            Divider()
            Button("Quit A-Worthy Desktop", systemImage: "power") { NSApp.terminate(nil) }
            if controller.lastError == nil, let notice = controller.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(palette.focus)
                    .lineLimit(1)
                Spacer(minLength: 4)
            } else if let error = controller.lastError {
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
