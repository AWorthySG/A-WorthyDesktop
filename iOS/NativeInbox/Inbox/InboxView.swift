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

private enum InboxFilter: String {
    case all = "All", unread = "Unread", vip = "VIP", saved = "Saved", later = "Later"

    var hint: String {
        switch self {
        case .vip: return "Open an alert and tap the star to prioritise that conversation in every mode."
        case .saved: return "Tap a bookmark to keep an alert on this iPhone until you remove it."
        case .later: return "Open an alert and choose Snooze to bring it back later."
        case .unread: return "You’ve read all your current alerts."
        case .all: return "Snoozed alerts are in Later."
        }
    }
}

private enum InboxGroup: Hashable {
    case day(Date), app(Source)
    var label: String {
        switch self {
        case let .app(source): return source.name
        case let .day(date):
            if Calendar.current.isDateInToday(date) { return "Today" }
            if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
            if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
            return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

// Scope an expansion to its section, so opening a chat today doesn't unfold older days.
private struct Conversation: Hashable {
    let group: InboxGroup
    let key: String
}

private struct FeedSection {
    let group: InboxGroup
    let count: Int
    let threads: [[InboxEntry]]

    init(group: InboxGroup, items: [InboxEntry], preferences: InboxPreferences, later: Bool) {
        self.group = group
        count = items.count
        if later {
            // Each reminder has its own return time.
            threads = items.map { [$0] }
        } else {
            let byName = Dictionary(grouping: items, by: \.conversationKey)
            threads = byName.values.sorted { lhs, rhs in
                let a = lhs[0], b = rhs[0]
                let aVIP = preferences.isVIP(a), bVIP = preferences.isVIP(b)
                return aVIP == bVIP ? a.date > b.date : aVIP
            }
        }
    }
}

struct InboxView: View {
    @ObservedObject var model: InboxModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @AppStorage("groupInboxByApp") private var byApp = false
    @ViewState private var filter = InboxFilter.all
    @ViewState private var query = ""
    @ViewState private var searching = false
    @FocusState private var searchFocused: Bool
    @ViewState private var expanded: UUID?
    @ViewState private var dismissed: InboxEntry?
    @ViewState private var toMark: [InboxEntry] = []
    @ViewState private var folded = Set<InboxGroup>()
    @ViewState private var opened = Set<Conversation>()

    private var style: InboxStyle { InboxStyle(dark: scheme == .dark) }
    private var scrollDashboard: Bool { typeSize.isAccessibilitySize || heightClass == .compact }

    private func visible(at now: Date) -> [InboxEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = model.entries.filter { item in
            if !term.isEmpty {
                return [item.source.name, item.title, item.subtitle, item.body]
                    .contains { $0.localizedStandardContains(term) }
            }
            if filter == .later { return item.isSnoozed(at: now) }
            if filter == .all && item.isSnoozed(at: now) { return false }
            switch filter {
            case .vip: return model.preferences.isVIP(item)
            case .saved: return item.saved
            case .unread: return !item.read
            default: return true
            }
        }
        if filter == .later {
            return result.sorted { ($0.snoozedUntil ?? .distantFuture) < ($1.snoozedUntil ?? .distantFuture) }
        }
        return result
    }

    var body: some View {
        let now = Date()
        let items = visible(at: now)
        let next = model.entries.compactMap(\.snoozedUntil).filter { $0 > now }.min()
        VStack(spacing: 10) {
            titleBar(items).padding(.top, 8)
            if !searching && !scrollDashboard { dashboard(at: now) }
            feed(items, now: now)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(style.wash.ignoresSafeArea())
        .foregroundStyle(style.text)
        .buttonStyle(.plain)
        .safeAreaInset(edge: .bottom) { undoBar }
        .onChange(of: query) { folded.removeAll() }
        .onChange(of: model.focus, initial: true) {
            guard let id = model.focus, let item = model.entries.first(where: { $0.id == id }) else { return }
            resetFilters()
            if item.isSnoozed() { filter = .later }
            opened.insert(Conversation(group: group(for: item), key: item.conversationKey))
            expanded = id
        }
        .task(id: next) {
            guard let next else { return }
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
            catch { return }
            model.refresh()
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
                    TextField("Search all alerts", text: $query)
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
                mascot("bell").resizable().scaledToFit().frame(width: 42, height: 42)
                    .accessibilityHidden(true)
                Text("Inbox")
                    .font(nunito(32, "Black", relativeTo: .title)).tracking(-0.9)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("A-Worthy Inbox").accessibilityAddTraits(.isHeader)
                circle("magnifyingglass", "Search all notifications") {
                    resetFilters()
                    searching = true
                }
                circle("checkmark.circle", "Mark filtered notifications as read") {
                    toMark = items.filter { !$0.read }
                }
                .disabled(!items.contains { !$0.read })
                circle("gearshape", "Notification health and settings") { model.showSetup = true }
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

    private func dashboard(at now: Date) -> some View {
        let entries = model.entries
        let later = entries.filter { $0.isSnoozed(at: now) }.count
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                tile(.unread, entries.filter { !$0.read }.count, "envelope.fill", 0xc7e5ff, 0x203f62)
                tile(.vip, entries.filter(model.preferences.isVIP).count, "star.fill", 0xffdf97, 0x57402a)
                tile(.saved, entries.filter(\.saved).count, "bookmark.fill", 0xded4ff, 0x453668)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 3) {
                    filterButton(.all)
                    filterButton(.later, count: later)
                }.padding(3).background(style.text.opacity(0.065), in: RoundedRectangle(cornerRadius: 16))
                modeMenu
            }
            if model.preferences.mode != .all {
                Text("Only VIPs and selected apps show banners. Other alerts stay in Inbox.")
                    .font(nunito(14, relativeTo: .footnote))
                    .multilineTextAlignment(.leading).foregroundStyle(style.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func tile(_ tab: InboxFilter, _ count: Int, _ glyph: String, _ light: Int, _ dark: Int) -> some View {
        let active = filter == tab
        let bg = ink(style.dark ? dark : light)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button { select(active ? .all : tab) } label: {
            VStack(spacing: 1) {
                HStack(spacing: 6) {
                    Image(systemName: glyph).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ink(style.dark ? light : dark))
                    Text(count, format: .number).font(nunito(24, "Black", relativeTo: .title2))
                        .monospacedDigit()
                }
                Text(tab.rawValue).font(nunito(15, "ExtraBold", relativeTo: .subheadline))
            }
            .lineLimit(1).minimumScaleFactor(0.65)
            .padding(.horizontal, 5).padding(.vertical, 9).frame(maxWidth: .infinity)
            .background(shape.fill(LinearGradient(colors: [bg, bg.opacity(0.54)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(active ? style.selected : style.text.opacity(0.06), lineWidth: active ? 2.5 : 1))
        }
        .accessibilityLabel("\(tab.rawValue), \(count)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func filterButton(_ tab: InboxFilter, count: Int = 0) -> some View {
        let active = filter == tab
        return Button { select(tab) } label: {
            HStack(spacing: 4) {
                Text(tab.rawValue)
                if count > 0 { Text(count, format: .number).monospacedDigit() }
            }
            .font(nunito(16, "ExtraBold")).lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(active ? style.onSelected : style.text)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(active ? style.selected : Color.clear, in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    private var modeLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: model.preferences.mode == .all ? "bell" : "bell.badge.fill")
            Text(model.preferences.mode.label).font(nunito(15, "ExtraBold"))
                .lineLimit(1).minimumScaleFactor(0.75)
            Image(systemName: "chevron.down").font(.caption.bold())
        }
        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 49)
        .background(style.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(style.text.opacity(0.1)))
    }

    private var modeMenu: some View {
        Menu {
            Section("Show banners for") {
                ForEach(InboxMode.allCases, id: \.self) { mode in
                    Button { model.setMode(mode) } label: {
                        if model.preferences.mode == mode { Label(mode.label, systemImage: "checkmark") }
                        else { Text(mode.label) }
                        if mode != .all {
                            Text(Source.allCases.filter(mode.allows).map(\.name).joined(separator: ", ") + " + VIPs")
                        }
                    }
                }
            }
        } label: { modeLabel }
        .menuStyle(.button)
        .accessibilityLabel("Alert mode, \(model.preferences.mode.label)")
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

    private func group(for item: InboxEntry) -> InboxGroup {
        let date = filter == .later ? (item.snoozedUntil ?? item.date) : item.date
        return byApp ? .app(item.source) : .day(Calendar.current.startOfDay(for: date))
    }

    private func sections(_ items: [InboxEntry]) -> [FeedSection] {
        let groups = Dictionary(grouping: items, by: group(for:))
        var added = Set<InboxGroup>()
        return items.compactMap { item in
            let key = group(for: item)
            guard added.insert(key).inserted, let alerts = groups[key] else { return nil }
            return FeedSection(group: key, items: alerts, preferences: model.preferences, later: filter == .later)
        }
    }

    private func feed(_ items: [InboxEntry], now: Date) -> some View {
        let target = model.focus.flatMap { id in expanded == id && items.contains { $0.id == id } ? id : nil }
        let sections = sections(items)
        return ScrollViewReader { proxy in
            rows {
                if scrollDashboard && !searching {
                    dashboard(at: now)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                }
                if items.isEmpty {
                    empty.frame(maxWidth: .infinity).padding(.vertical, 24)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                }
                ForEach(sections, id: \.group) { section in
                    sectionHeader(section, isFirst: section.group == sections.first?.group)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                    if !folded.contains(section.group) {
                        ForEach(section.threads, id: \.first?.id) { thread in
                            let key = Conversation(group: section.group, key: thread[0].conversationKey)
                            let isOpen = opened.contains(key)
                            let shown = isOpen ? thread[...] : thread.prefix(1)
                            ForEach(shown) { item in
                                card(item, now: now, threadCount: item.id == thread[0].id ? thread.count : 1,
                                     threadOpen: isOpen, key: key)
                                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 7, trailing: 0))
                                    .id(item.id)
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { model.refresh() }
            .task(id: target) {
                guard let id = target else { return }
                await Task.yield()
                guard !Task.isCancelled, model.focus == id else { return }
                proxy.scrollTo(id, anchor: .center)
                model.focus = nil
            }
        }
    }

    private func sectionHeader(_ section: FeedSection, isFirst: Bool) -> some View {
        let key = section.group
        let isClosed = folded.contains(key)
        return HStack(spacing: 5) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    if isClosed { folded.remove(key) } else { folded.insert(key) }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: isClosed ? "chevron.right" : "chevron.down").font(.footnote.bold())
                    Text(key.label).font(nunito(19, "Black", relativeTo: .headline))
                    Text(section.count, format: .number).font(nunito(14, "ExtraBold"))
                        .foregroundStyle(style.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(isClosed ? "Expand group" : "Collapse group")
            Spacer(minLength: 2)
            if isFirst { controls }
        }.padding(.horizontal, 3)
    }

    private func card(_ item: InboxEntry, now: Date, threadCount: Int, threadOpen: Bool, key: Conversation) -> some View {
        InboxCard(entry: item, style: style, expanded: expanded == item.id, showDay: byApp || filter == .later,
                  vip: model.preferences.isVIP(item), sleeping: item.isSnoozed(at: now),
                  threadCount: threadCount, threadOpen: threadOpen,
                  toggle: { toggle(item) }, save: { model.toggleSaved(item) },
                  mark: { model.toggleRead(item) }, open: { model.open(item) },
                  remove: { remove(item) }, star: { model.toggleVIP(item) },
                  snooze: { model.snooze(item, until: $0) },
                  toggleThread: {
                      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                          if threadOpen { opened.remove(key) } else { opened.insert(key) }
                      }
                  })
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
    }

    private var controls: some View {
        Button {
            byApp.toggle()
            folded.removeAll()
            opened.removeAll()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                Text(byApp ? "By app" : "By date")
            }.font(nunito(15, "ExtraBold")).foregroundStyle(style.secondary).frame(minHeight: 44)
        }.accessibilityHint(byApp ? "Group by date" : "Group by app")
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
                Text("Alerts expire after seven days. Bookmarks stay until removed.")
                    .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
            } else {
                Image(systemName: !query.isEmpty ? "magnifyingglass" : filter == .saved ? "bookmark" : "checkmark.circle")
                    .font(.largeTitle).foregroundStyle(style.secondary)
                Text(!query.isEmpty ? "No matching alerts" : filter == .unread ? "All caught up" : "Nothing here yet")
                    .font(nunito(23, "Black"))
                if query.isEmpty { Text(filter.hint).font(nunito(16)).foregroundStyle(style.secondary) }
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

    private func select(_ tab: InboxFilter) {
        expanded = nil
        filter = tab
        folded.removeAll()
        opened.removeAll()
    }

    private func stopSearching() {
        query = ""
        searchFocused = false
        searching = false
    }

    private func resetFilters() {
        stopSearching()
        select(.all)
    }
}

private struct InboxCard: View {
    let entry: InboxEntry
    let style: InboxStyle
    let expanded: Bool
    let showDay: Bool
    let vip: Bool
    let sleeping: Bool
    let threadCount: Int
    let threadOpen: Bool
    let toggle: () -> Void
    let save: () -> Void
    let mark: () -> Void
    let open: () -> Void
    let remove: () -> Void
    let star: () -> Void
    let snooze: (Date?) -> Void
    let toggleThread: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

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
                    HStack(alignment: expanded ? .top : .center, spacing: 11) {
                        if !typeSize.isAccessibilitySize {
                            mascot(entry.source.rawValue).resizable().scaledToFit()
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.source.name).font(nunito(18, "Black", relativeTo: .headline))
                                    .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
                                if !entry.read {
                                    Circle().fill(tint).frame(width: 8, height: 8).accessibilityLabel("Unread")
                                }
                                if vip {
                                    Image(systemName: "star.fill").foregroundStyle(style.dark ? ink(0xffdf97) : ink(0x875000))
                                        .accessibilityLabel("VIP")
                                }
                                Spacer(minLength: 2)
                                if !typeSize.isAccessibilitySize && !sleeping && !showDay {
                                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                                        .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
                                        .lineLimit(1).minimumScaleFactor(0.75)
                                }
                            }
                            summary.font(nunito(16)).lineLimit(expanded ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true).privacySensitive()
                                .padding(.trailing, 32)
                            if sleeping, let date = entry.snoozedUntil {
                                Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                                    .font(nunito(14, "ExtraBold", relativeTo: .footnote)).padding(.trailing, 32)
                            }
                            if typeSize.isAccessibilitySize || (sleeping && expanded) || (showDay && !sleeping) {
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
                                    .padding(.trailing, 32)
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 13)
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
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Button(action: open) {
                            Label("Open", systemImage: "arrow.up.right")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(style.onSelected)
                                .background(style.selected, in: RoundedRectangle(cornerRadius: 14))
                        }.accessibilityLabel("Open " + entry.source.name)
                        Button(action: mark) {
                            Label(entry.read ? "Unread" : "Read", systemImage: entry.read ? "envelope" : "checkmark")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(style.surface, in: RoundedRectangle(cornerRadius: 14))
                        }.accessibilityLabel(entry.read ? "Mark unread" : "Mark read")
                        Button(action: remove) {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                                .background(style.surface, in: RoundedRectangle(cornerRadius: 14))
                        }.accessibilityLabel("Dismiss notification")
                    }
                    HStack(spacing: 5) {
                        if entry.canVIP {
                            Button(action: star) {
                                Label(vip ? "VIP" : "Make VIP", systemImage: vip ? "star.fill" : "star")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityLabel(vip ? "Remove conversation from VIPs" : "Mark conversation as VIP")
                            .accessibilityHint("VIP conversations show banners in every mode")
                        }
                        if sleeping {
                            Button { snooze(nil) } label: {
                                Label("Unsnooze", systemImage: "clock.badge.xmark")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        } else {
                            Menu {
                                Button("In 15 minutes") { snooze(Date().addingTimeInterval(900)) }
                                Button("In one hour") { snooze(Date().addingTimeInterval(3600)) }
                                Button("Tomorrow at 9 am") {
                                    let calendar = Calendar.current
                                    if let next = calendar.date(byAdding: .day, value: 1, to: Date()),
                                       let time = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: next) {
                                        snooze(time)
                                    }
                                }
                            } label: {
                                Label("Snooze", systemImage: "clock")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }.menuStyle(.button)
                        }
                    }
                }
                .font(nunito(15, "ExtraBold")).padding(10)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .minimumScaleFactor(0.75)
            }
            if threadCount > 1 {
                Divider().padding(.horizontal, 14)
                Button(action: toggleThread) {
                    HStack(spacing: 7) {
                        Image(systemName: "bubble.left.and.bubble.right")
                        Text(threadOpen ? "Hide earlier alerts" : "Show \(threadCount - 1) earlier")
                        Image(systemName: threadOpen ? "chevron.up" : "chevron.down")
                    }.font(nunito(15, "ExtraBold"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
        .background {
            shape.fill(LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: style.text.opacity(0.05), radius: 1, y: 2)
        }
        .overlay(shape.strokeBorder(tint.opacity(0.30)))
    }
}
