import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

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
    @ViewState private var selection: LauncherEntry.ID?

    public init(controller: DesktopFeaturesController) {
        self.controller = controller
    }

    private var palette: DesktopFeaturesPalette {
        controller.palette ?? .standard(dark: colorScheme == .dark)
    }

    private var results: [LauncherEntry] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return controller.applications.filter {
            (layout == .applications || $0.favorite) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }.sorted {
            if $0.favorite != $1.favorite { return $0.favorite }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Launcher")
                    .font(featureFont(size: 27, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Add Applications", systemImage: "plus", action: controller.chooseApplications)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .accessibilityHidden(true)
                TextField("Search saved applications", text: $query)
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
        .onAppear { searchFocused = true }
        .onChange(of: results.map(\.id), initial: true) {
            if !results.contains(where: { $0.id == selection }) {
                selection = results.first?.id
            }
        }
    }

    private var emptyState: some View {
        let message = if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            "No applications match your search."
        } else if layout == .dock {
            "Star an application to place it in your Dock layout."
        } else {
            "Choose the applications you want in your launcher."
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
                    ForEach(results) { entry in
                        tile(entry)
                            .id(entry.id)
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

    private func tile(_ entry: LauncherEntry) -> some View {
        let dock = layout == .dock
        let outline = entry.id == selection ? palette.focus : palette.outline
        return Group {
            if dock {
                VStack(spacing: 4) {
                    launchButton(entry, dock: true)
                    controls(entry)
                }
            } else {
                HStack(spacing: 4) {
                    launchButton(entry, dock: false)
                    controls(entry)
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

    private func launchButton(_ entry: LauncherEntry, dock: Bool) -> some View {
        Button {
            selection = entry.id
            controller.launch(entry)
        } label: {
            let stack = dock ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 9))
            stack {
                Image(nsImage: controller.icon(for: entry))
                    .resizable()
                    .scaledToFit()
                    .frame(width: dock ? 42 : 25, height: dock ? 42 : 25)
                    .accessibilityHidden(true)
                Text(entry.name)
                    .font(featureFont(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: dock ? .center : .leading)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(entry.name)")
        .help("Open \(entry.name)")
    }

    private func controls(_ entry: LauncherEntry) -> some View {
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

    private func launchSelection() {
        guard let entry = results.first(where: { $0.id == selection }) else { return }
        controller.launch(entry)
    }

    private func moveSelection(by direction: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .ignored }
        let index = results.firstIndex(where: { $0.id == selection }) ?? (direction > 0 ? -1 : results.count)
        selection = results[min(max(0, index + direction), results.count - 1)].id
        return .handled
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
            if controller.mascotAvailable {
                Button(
                    controller.mascotVisible ? "Hide Baby A-Worthling" : "Show Baby A-Worthling",
                    systemImage: "sparkles"
                ) { controller.setMascotVisible(!controller.mascotVisible) }
            }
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
private func featureFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
    for name in ["Nunito", "Nunito-Regular"] where NSFont(name: name, size: size) != nil {
        return .custom(name, size: size).weight(weight)
    }
    return .system(size: size, weight: weight, design: .rounded)
}
