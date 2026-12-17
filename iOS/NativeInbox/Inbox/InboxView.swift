import SwiftUI

// Select the SwiftUI property wrapper even when the standalone SDK lacks the State macro.
private typealias ViewState<Value> = SwiftUI.State<Value>

private func ink(_ hex: Int) -> Color {
    Color(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
}

private func nunito(_ size: CGFloat, _ face: String = "Bold", relativeTo style: Font.TextStyle = .body) -> Font {
    .custom("Nunito-" + face, size: size, relativeTo: style)
}

private func mascot(_ name: String) -> Image {
    #if os(macOS)
    if let image = NSImage(named: name) { return Image(nsImage: image) }
    #endif
    return Image(name)
}

private struct InboxStyle {
    let dark: Bool
    var text: Color { ink(dark ? 0xf3f1fa : 0x192a43) }
    var secondary: Color { ink(dark ? 0xc0c9db : 0x516179) }
    var selected: Color { ink(dark ? 0xffdf9f : 0x1c2d49) }
    var onSelected: Color { dark ? ink(0x172640) : .white }
    var surface: Color { dark ? ink(0x303a51) : Color.white.opacity(0.78) }
    var wash: LinearGradient {
        let colours = dark ? [0x26283d, 0x161f35, 0x18253e] : [0xfff5e8, 0xfffaf4, 0xf7f9ff]
        return LinearGradient(colors: colours.map(ink), startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private extension Source {
    var palette: (start: Int, end: Int, accent: Int, shadow: Int) {
        switch self {
        case .whatsapp:  (0xd7f5e4, 0xe9fbef, 0x168757, 0x1b413c)
        case .telegram:  (0xd6edff, 0xebf6ff, 0x2278c6, 0x1e3b5e)
        case .messages:  (0xeadfff, 0xf4efff, 0x8a55d3, 0x403360)
        case .mail:      (0xffe3d3, 0xfff1e6, 0xd96336, 0x54363a)
        case .facebook:  (0xdbe7ff, 0xeef4ff, 0x2367d0, 0x183d73)
        case .instagram: (0xffe3ec, 0xf6e7ff, 0xb63676, 0x623651)
        case .chatgpt:   (0xd0f4ee, 0xe5fcf8, 0x11847a, 0x184747)
        case .rednote:   (0xffdcde, 0xffefea, 0xc72d44, 0x722839)
        case .claude:    (0xffebd3, 0xfff6eb, 0xba502c, 0x663c32)
        }
    }
}

private enum InboxFilter: String, CaseIterable { case all = "All", unread = "Unread", saved = "Saved" }
private enum InboxGroup: Hashable {
    case day(Date), app(Source)

    var label: String {
        switch self {
        case let .app(source): return source.name
        case let .day(date):
            if Calendar.current.isDateInToday(date) { return "Today" }
            if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
            return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

struct InboxView: View {
    @ObservedObject var model: InboxModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("groupInboxByApp") private var byApp = false
    @ViewState private var filter = InboxFilter.all
    @ViewState private var query = ""
    @ViewState private var searching = false
    @FocusState private var searchFocused: Bool
    @ViewState private var expanded: UUID?
    @ViewState private var dismissed: InboxEntry?
    @ViewState private var toMark: [InboxEntry] = []

    private var style: InboxStyle { InboxStyle(dark: scheme == .dark) }
    private var unreadCount: Int { model.entries.lazy.filter { !$0.read }.count }
    private var visible: [InboxEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.entries.filter { item in
            if filter == .saved && !item.saved { return false }
            if filter == .unread && item.read { return false }
            if term.isEmpty { return true }
            return [item.source.name, item.title, item.subtitle, item.body]
                .contains { $0.localizedStandardContains(term) }
        }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let items = visible
        VStack(spacing: 10) {
            titleBar(items).padding(.top, 8)
            filters
            if items.isEmpty {
                rows {
                    empty.frame(maxWidth: .infinity).padding(.vertical, 30)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                }.refreshable { model.refresh() }
            } else {
                feed(items)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(style.wash.ignoresSafeArea())
        .foregroundStyle(style.text)
        .buttonStyle(.plain)
        .safeAreaInset(edge: .bottom) { undoBar }
        .onChange(of: filter) { if model.focus == nil { expanded = nil } }
        .onChange(of: model.focus, initial: true) {
            if model.focus != nil { resetFilters() }
        }
        .confirmationDialog(toMark.count == 1 ? "Mark this alert as read?" : "Mark \(toMark.count) alerts as read?", isPresented: Binding(
            get: { !toMark.isEmpty }, set: { if !$0 { toMark = [] } }
        ), titleVisibility: .visible, presenting: toMark) { alerts in
            Button("Mark as read") { model.markRead(alerts) }
        }
    }

    @ViewBuilder private func titleBar(_ items: [InboxEntry]) -> some View {
        if searching {
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Search apps, names or text", text: $query)
                        .focused($searchFocused)
                        .onAppear { searchFocused = true }
                        .autocorrectionDisabled()
                        .onSubmit { searchFocused = false }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(style.surface, in: RoundedRectangle(cornerRadius: 16))
                Button("Cancel") { stopSearching() }
            }.font(nunito(16))
        } else {
            HStack(spacing: 7) {
                Text("Notifications")
                    .font(nunito(32, "Black", relativeTo: .title)).tracking(-0.9)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                circle("magnifyingglass", "Search notifications") { searching = true }
                circle("checkmark.circle", "Mark visible notifications as read") {
                    toMark = items.filter { !$0.read }
                }
                .disabled(!items.contains { !$0.read })
                circle("gearshape", "Notification setup and tests") { model.showSetup = true }
            }
        }
    }

    private func circle(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                .frame(width: 44, height: 44).background(style.surface, in: Circle())
                .overlay(Circle().strokeBorder(style.text.opacity(0.10)))
        }.accessibilityLabel(label)
    }

    private var filters: some View {
        HStack(spacing: 3) {
            ForEach(InboxFilter.allCases, id: \.self) { tab in
                let current = filter == tab
                Button { filter = tab } label: {
                    HStack(spacing: 5) {
                        if tab == .saved { Image(systemName: "bookmark") }
                        Text(tab.rawValue).font(nunito(16, "ExtraBold"))
                        if tab == .unread {
                            Text(unreadCount, format: .number).font(nunito(14, "Black"))
                                .foregroundStyle(ink(0x582925)).padding(.horizontal, 6)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(ink(0xffcfad), in: Capsule())
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(current ? style.onSelected : style.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(current ? style.selected : Color.clear, in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
        .padding(4).background(style.text.opacity(0.065), in: RoundedRectangle(cornerRadius: 17))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder private func rows<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if os(macOS)
        // A pure SwiftUI host for rendering the same rows with ImageRenderer on Mac.
        let children = content()
        GeometryReader { space in
            VStack(spacing: 10) { children }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: space.size.width, height: space.size.height, alignment: .top).clipped()
        }
        #else
        List { content() }.listStyle(.plain).scrollContentBackground(.hidden)
        #endif
    }

    private func feed(_ items: [InboxEntry]) -> some View {
        // A tapped banner can initially be hidden by the Unread or Saved filter.
        let target = model.focus.flatMap { id in items.contains { $0.id == id } ? id : nil }
        let groups = Dictionary(grouping: items) {
            byApp ? InboxGroup.app($0.source) : .day(Calendar.current.startOfDay(for: $0.date))
        }
        let keys = groups.keys.sorted { (groups[$0]?.first?.date ?? .distantPast) > (groups[$1]?.first?.date ?? .distantPast) }
        return ScrollViewReader { proxy in
            rows {
                ForEach(keys, id: \.self) { key in
                    HStack {
                        Text(key.label).font(nunito(20, "Black", relativeTo: .headline))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if key == keys.first { controls }
                    }
                    .frame(minHeight: 44).padding(.horizontal, 4)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                    ForEach(groups[key] ?? []) { item in
                        InboxCard(entry: item, style: style, expanded: expanded == item.id, showDay: byApp,
                                  toggle: { toggle(item) }, save: { model.toggleSaved(item) },
                                  mark: { model.toggleRead(item) }, open: { model.open(item) },
                                  remove: { remove(item) })
                            #if os(iOS)
                            .swipeActions(edge: .trailing) {
                                Button("Dismiss", systemImage: "xmark", role: .destructive) { remove(item) }
                            }
                            .swipeActions(edge: .leading) {
                                Button(item.read ? "Mark unread" : "Mark read", systemImage: item.read ? "envelope" : "envelope.open") {
                                    model.toggleRead(item)
                                }.tint(.blue)
                            }
                            #endif
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 7, trailing: 0))
                            .id(item.id)
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { model.refresh() }
            .task(id: target) {
                guard let id = target else { return }
                await Task.yield()
                guard !Task.isCancelled, model.focus == id else { return }
                expanded = id
                proxy.scrollTo(id, anchor: .center)
                model.focus = nil
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button { model.refresh() } label: {
                Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
            }.accessibilityLabel("Refresh inbox")
            Button { byApp.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text(byApp ? "By app" : "By date")
                }.frame(minHeight: 44)
            }.accessibilityHint(byApp ? "Group by date" : "Group by app")
        }
        .font(nunito(15, "ExtraBold")).foregroundStyle(style.secondary)
    }

    @ViewBuilder private var empty: some View {
        let first = model.entries.isEmpty && query.isEmpty && filter == .all
        VStack(spacing: 14) {
            if first {
                mascot("bell").resizable().scaledToFit().frame(width: 116, height: 116)
                    .shadow(color: style.text.opacity(0.09), radius: 8, y: 5)
                    .accessibilityHidden(true)
                Text("A-Worthy Inbox").font(nunito(28, "Black", relativeTo: .title))
                Text("Test a banner on your Lock Screen, then connect your apps in Shortcuts.")
                    .font(nunito(17)).foregroundStyle(style.secondary).frame(maxWidth: 305)
                HStack(spacing: 3) {
                    ForEach(Source.allCases, id: \.self) { source in
                        mascot(source.rawValue).resizable().scaledToFit().frame(maxWidth: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                .accessibilityHidden(true).padding(.vertical, 6)
                Button { model.showSetup = true } label: {
                    Label("Set up and test", systemImage: "bell.badge")
                        .font(nunito(17, "ExtraBold")).padding(.horizontal, 22).frame(minHeight: 50)
                        .foregroundStyle(style.onSelected).background(style.selected, in: Capsule())
                }
                Text("Alerts stay on this iPhone for seven days.")
                    .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
            } else {
                Image(systemName: !query.isEmpty ? "magnifyingglass" : filter == .saved ? "bookmark" : "checkmark.circle")
                    .font(.largeTitle).foregroundStyle(style.secondary)
                Text(!query.isEmpty ? "No matching alerts" : filter == .saved ? "No saved alerts" : "All caught up")
                    .font(nunito(23, "Black"))
                Button("Show all notifications") { resetFilters() }.font(nunito(16, "ExtraBold"))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(style.surface, in: Capsule())
            }
        }.multilineTextAlignment(.center)
    }

    @ViewBuilder private var undoBar: some View {
        if let dismissed {
            HStack {
                Text("Alert dismissed").font(nunito(16))
                Spacer()
                Button("Undo") {
                    model.restore(dismissed)
                    self.dismissed = nil
                }.font(nunito(16, "Black")).frame(minWidth: 52, minHeight: 44)
            }
            .foregroundStyle(style.onSelected).padding(.horizontal, 18).padding(.vertical, 4)
            .background(style.selected, in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 16)
            .task(id: dismissed.id) {
                try? await Task.sleep(for: .seconds(7))
                if !Task.isCancelled { self.dismissed = nil }
            }
        }
    }

    private func toggle(_ item: InboxEntry) {
        searchFocused = false
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            expanded = expanded == item.id ? nil : item.id
        }
    }

    private func remove(_ item: InboxEntry) {
        model.dismiss(item)
        dismissed = item
        if expanded == item.id { expanded = nil }
    }

    private func stopSearching() {
        query = ""
        searchFocused = false
        searching = false
    }

    private func resetFilters() {
        stopSearching()
        filter = .all
    }
}

private struct InboxCard: View {
    let entry: InboxEntry
    let style: InboxStyle
    let expanded: Bool
    let showDay: Bool
    let toggle: () -> Void
    let save: () -> Void
    let mark: () -> Void
    let open: () -> Void
    let remove: () -> Void

    private var summary: Text {
        let title = entry.title
        let detail = entry.subtitle == title ? "" : entry.subtitle
        let subject = [title, detail].filter { !$0.isEmpty }.joined(separator: " · ")
        if subject.isEmpty { return Text(entry.body.isEmpty ? "New notification" : entry.body) }
        let lead = Text(subject).font(nunito(16, "ExtraBold"))
        if entry.body.isEmpty || entry.body == subject { return lead }
        let message = Text(entry.body)
        return expanded ? Text("\(lead)\n\(message)") : Text("\(lead) · \(message)")
    }

    var body: some View {
        let palette = entry.source.palette
        let tint = ink(style.dark ? palette.start : palette.accent)
        let start = ink(style.dark ? palette.shadow : palette.start)
        let end = ink(style.dark ? 0x242c42 : palette.end)
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Button(action: toggle) {
                    HStack(alignment: expanded ? .top : .center, spacing: 13) {
                        mascot(entry.source.rawValue).resizable().scaledToFit()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text(entry.source.name).font(nunito(19, "Black", relativeTo: .headline))
                                if !entry.read {
                                    Circle().fill(tint).frame(width: 8, height: 8).accessibilityLabel("Unread")
                                }
                                Spacer(minLength: 2)
                                if Calendar.current.isDateInToday(entry.date) {
                                    Text(entry.date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                                        .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
                                        .lineLimit(1).minimumScaleFactor(0.75)
                                }
                            }
                            summary.font(nunito(16)).lineLimit(expanded ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true).privacySensitive()
                                .padding(.trailing, 30)
                            Text(entry.date.formatted(date: showDay ? .abbreviated : .omitted, time: .shortened))
                                .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
                                .padding(.trailing, 34)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading).contentShape(Rectangle())
                }
                .accessibilityHint(expanded ? "Collapse notification" : "Show details and actions")
                Button(action: save) {
                    Image(systemName: entry.saved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(entry.saved ? style.selected : style.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(entry.saved ? "Remove bookmark" : "Save notification")
            }
            if expanded {
                Divider().padding(.horizontal, 14)
                ViewThatFits(in: .horizontal) {
                    actions(compact: false).fixedSize(horizontal: true, vertical: false)
                    actions(compact: true)
                }.padding(10)
            }
        }
        .background {
            shape.fill(LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: style.text.opacity(0.05), radius: 1, y: 2)
        }
        .overlay(shape.strokeBorder(tint.opacity(0.30)))
    }

    private func actions(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button(action: open) {
                Label(compact ? "Open" : "Open " + entry.source.name, systemImage: "arrow.up.right")
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .foregroundStyle(style.onSelected)
                    .background(style.selected, in: RoundedRectangle(cornerRadius: 14))
            }
            Button(action: mark) {
                Label(entry.read ? "Mark unread" : "Mark read", systemImage: entry.read ? "envelope" : "checkmark")
                    .padding(.horizontal, 10).frame(minHeight: 44)
                    .background(style.surface, in: RoundedRectangle(cornerRadius: 14))
            }
            Button(action: remove) {
                Image(systemName: "xmark").frame(width: 44, height: 44)
                    .background(style.surface, in: RoundedRectangle(cornerRadius: 14))
            }.accessibilityLabel("Dismiss notification")
        }.font(nunito(15, "ExtraBold"))
    }
}
