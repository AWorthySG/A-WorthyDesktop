import DesktopCore
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

/// One row in the launcher: an application or a folder, document or website shortcut.
enum LauncherItem: Identifiable {
    case app(LauncherEntry)
    case shortcut(LauncherShortcut)

    var id: UUID {
        switch self {
        case .app(let entry): entry.id
        case .shortcut(let shortcut): shortcut.id
        }
    }

    var name: String {
        switch self {
        case .app(let entry): entry.name
        case .shortcut(let shortcut): shortcut.name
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
        return shortcuts.map(LauncherItem.shortcut) + applications.map(LauncherItem.app)
    }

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
                TextField("Search apps, folders, files and websites", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit(launchSelection)
                    .onKeyPress(.downArrow) { moveSelection(by: 1) }
                    .onKeyPress(.upArrow) { moveSelection(by: -1) }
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

            if results.isEmpty {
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
        .onExitCommand { controller.hideLauncher() }
        .onChange(of: results.map(\.id), initial: true) {
            if !results.contains(where: { $0.id == selection }) {
                selection = results.first?.id
            }
        }
        .sheet(isPresented: $addingWebsite) {
            WebsiteShortcutForm(controller: controller, palette: palette, isPresented: $addingWebsite)
        }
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
        .accessibilityLabel("Open \(item.name)")
        .help("Open \(item.name)")
    }

    @ViewBuilder
    private func controls(_ item: LauncherItem) -> some View {
        switch item {
        case .app(let entry): applicationControls(entry)
        case .shortcut(let shortcut): shortcutControls(shortcut)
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
                StatusAgenda(agenda: controller.agenda, palette: palette)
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

    var body: some View {
        TimelineView(.everyMinute) { entry in
            TodayList(agenda: agenda.snapshot, date: entry.date, palette: palette, inset: 0, width: nil)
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
