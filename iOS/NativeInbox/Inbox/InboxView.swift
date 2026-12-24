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

private extension InboxCategory {
    var appearance: (symbol: String, start: Int, end: Int, accent: Int, shadow: Int) {
        switch self {
        case .family:         ("heart.fill", 0xffdae3, 0xfff1eb, 0x893355, 0x513047)
        case .teaching:       ("graduationcap.fill", 0xccf2e5, 0xe5faf1, 0x116046, 0x1b413c)
        case .administration: ("tray.full.fill", 0xffecb6, 0xfff8e4, 0x754713, 0x4a3c24)
        case .development:    ("chevron.left.forwardslash.chevron.right", 0xd6edff, 0xe8f9ff, 0x164e82, 0x1e3b5e)
        case .social:         ("bubble.left.and.bubble.right.fill", 0xddd8ff, 0xf2efff, 0x56368d, 0x403360)
        case .promotions:     ("tag.fill", 0xe2e5ea, 0xf4f5f7, 0x414e5a, 0x343d48)
        case .other:          ("square.grid.2x2.fill", 0xffe3d1, 0xfff3ec, 0x804120, 0x583c36)
        }
    }
}

enum InboxFilter: String, CaseIterable {
    case all = "All", unread = "Unread", vip = "VIP", reply = "To reply", saved = "Saved", later = "Later"

    var title: String { self == .reply ? "Needs a reply" : rawValue }
    var hint: String {
        switch self {
        case .vip: return "Open an alert and tap the star to prioritise that conversation."
        case .saved: return "Tap a bookmark to keep an alert on this iPhone until you remove it."
        case .later: return "Open an alert and choose Snooze to bring it back later."
        case .unread: return "You’ve read all your current alerts."
        case .reply: return "Swipe right on an alert and choose Needs a reply to keep it here."
        case .all: return "Snoozed alerts are in Later."
        }
    }
}

struct AlertSearch: Equatable {
    var term = ""
    var sender = ""
    var source: Source?
    var category: InboxCategory?
    var from: Date?
    var through: Date?

    var refinements: Int {
        [!sender.isEmpty, source != nil, category != nil, from != nil || through != nil].filter { $0 }.count
    }

    func results(in entries: [InboxEntry], filter: InboxFilter, prefs: InboxPreferences, now: Date,
                 expanded: UUID? = nil) -> [InboxEntry] {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = from.map { Calendar.current.startOfDay(for: $0) } ?? .distantPast
        let end = through.flatMap { Calendar.current.dateInterval(of: .day, for: $0)?.end } ?? .distantFuture
        let includeSnoozes = !query.isEmpty || refinements > 0
        let matches = entries.filter { item in
            guard item.date >= start, item.date < end else { return false }
            if let source, item.source != source { return false }
            switch filter {
            case .all: if !includeSnoozes && item.isSnoozed(at: now) { return false }
            case .later: if !item.isSnoozed(at: now) { return false }
            case .vip: if !prefs.isVIP(item) { return false }
            case .unread: if item.read && item.id != expanded { return false }
            case .saved: if !item.saved { return false }
            case .reply: if !item.needsReply { return false }
            }
            if !name.isEmpty && !item.title.localizedStandardContains(name) && !item.subtitle.localizedStandardContains(name) {
                return false
            }
            if let category, prefs.category(for: item) != category { return false }
            return query.isEmpty || [item.title, item.subtitle, item.source.name, item.body].contains {
                $0.localizedStandardContains(query)
            }
        }
        if filter == .later {
            return matches.sorted { ($0.snoozedUntil ?? .distantFuture) < ($1.snoozedUntil ?? .distantFuture) }
        }
        return matches
    }
}

private struct SearchOptions: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var search: AlertSearch
    var body: some View {
        NavigationStack {
            Form {
                Section("Match all of these") {
                    Picker("App", selection: $search.source) {
                        Text("Any app").tag(nil as Source?)
                        ForEach(Source.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                    }
                    TextField("Sender or conversation", text: $search.sender).autocorrectionDisabled()
                    Picker("Category", selection: $search.category) {
                        Text("Any category").tag(nil as InboxCategory?)
                        ForEach(InboxCategory.allCases, id: \.self) {
                            Label($0.label, systemImage: $0.appearance.symbol).tag(Optional($0))
                        }
                    }
                }
                Section("Received") {
                    date("From", $search.from, before: search.through ?? .now)
                    date("Through", $search.through, after: search.from ?? .distantPast)
                }
                Button("Clear filters") { search = AlertSearch(term: search.term) }
            }
            .font(nunito(16))
            .navigationTitle("Search filters")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func date(_ title: String, _ value: Binding<Date?>, after: Date = .distantPast, before: Date = .now) -> some View {
        let range = min(after, before)...before
        return Group {
            Toggle(title, isOn: Binding(get: { value.wrappedValue != nil }, set: { value.wrappedValue = $0 ? before : nil }))
            if value.wrappedValue != nil {
                DatePicker(title, selection: Binding(get: { value.wrappedValue ?? before }, set: { value.wrappedValue = $0 }),
                           in: range, displayedComponents: .date)
            }
        }
    }
}

enum InboxGroup: Hashable {
    case day(Date), app(Source), priority
    var label: String {
        switch self {
        case .priority: return "Priority"
        case let .app(source): return source.name
        case let .day(date):
            if Calendar.current.isDateInToday(date) { return "Today" }
            if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
            if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
            return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

private struct Conversation: Hashable {
    let group: InboxGroup
    let key: String
}

struct FeedSection {
    let group: InboxGroup
    let count: Int
    let threads: [[InboxEntry]]

    init(group: InboxGroup, items: [InboxEntry], preferences: InboxPreferences, later: Bool) {
        self.group = group
        count = items.count
        if later {
            threads = items.map { [$0] }
        } else {
            // Rank the whole conversation once, keeping its latest preview on top.
            let ranked = Dictionary(grouping: items, by: \.conversationKey).values.map { thread in
                let rank = group == .priority
                    ? (thread.map(preferences.priority).max() ?? 0)
                    : (preferences.isVIP(thread[0]) ? 1 : 0)
                return (rank, thread)
            }
            threads = ranked.sorted { a, b in
                if a.0 != b.0 { return a.0 > b.0 }
                if a.1[0].date != b.1[0].date { return a.1[0].date > b.1[0].date }
                return a.1[0].id.uuidString < b.1[0].id.uuidString
            }.map(\.1)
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
    @AppStorage("priorityInbox") private var prioritised = true
    @ViewState private var filter = InboxFilter.all
    @ViewState private var search = AlertSearch()
    @ViewState private var showingSearchOptions = false
    @ViewState private var searching = false
    @FocusState private var searchFocused: Bool
    @ViewState private var expanded: UUID?
    @ViewState private var dismissed: InboxEntry?
    @ViewState private var toMark: [InboxEntry] = []
    @ViewState private var folded = Set<InboxGroup>()
    @ViewState private var opened = Set<Conversation>()

    private var style: InboxStyle { InboxStyle(dark: scheme == .dark) }
    private var scrollDashboard: Bool { typeSize.isAccessibilitySize || heightClass == .compact }

    private var priorityActive: Bool { prioritised && !byApp && filter != .later }

    private func nextChange(_ now: Date) -> Date? {
        let dates = model.entries.compactMap(\.snoozedUntil) + Array(model.preferences.mutes.values)
            + [model.preferences.teachingUntil, model.preferences.promotionsMutedUntil].compactMap { $0 }
        return dates.filter { $0 > now }.min()
    }

    var body: some View {
        let now = Date()
        let items = search.results(in: model.entries, filter: filter, prefs: model.preferences, now: now, expanded: expanded)
        let next = nextChange(now)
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
        .sheet(isPresented: $showingSearchOptions) {
            SearchOptions(search: $search)
        }
        .onChange(of: search) { folded.removeAll() }
        .onChange(of: model.replyFilterRequested, initial: true) {
            guard model.replyFilterRequested else { return }
            stopSearching()
            select(.reply)
            model.replyFilterRequested = false
        }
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
            HStack(spacing: 9) {
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Search alerts", text: $search.term)
                        .focused($searchFocused)
                        .onAppear { searchFocused = true }
                        .autocorrectionDisabled()
                        .onSubmit { searchFocused = false }
                    if !search.term.isEmpty {
                        Button { search.term = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(style.surface, in: RoundedRectangle(cornerRadius: 16))
                Button("Cancel") { stopSearching() }
            }.font(nunito(16))
            HStack {
                Menu {
                    ForEach(InboxFilter.allCases, id: \.self) { tab in
                        Button(tab.title) { select(tab) }
                    }
                } label: { Label(filter.title, systemImage: "chevron.down").frame(minHeight: 44) }
                Spacer()
                Button {
                    searchFocused = false
                    showingSearchOptions = true
                } label: {
                    Label(search.refinements == 0 ? "Filters" : "Filters (\(search.refinements))",
                          systemImage: "line.3.horizontal.decrease.circle")
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(style.surface, in: Capsule())
            }.font(nunito(16, "ExtraBold"))
        } else {
            HStack(spacing: 7) {
                mascot("bell").resizable().scaledToFit().frame(width: 42, height: 42).accessibilityHidden(true)
                Text("Inbox")
                    .font(nunito(32, "Black", relativeTo: .title)).tracking(-0.9)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("A-Worthy Inbox").accessibilityAddTraits(.isHeader)
                circle("magnifyingglass", "Search notifications") { searching = true }
                Menu {
                    Button { briefing(lesson: false) } label: { Label("Daily briefing", systemImage: "sun.max") }
                    if model.preferences.teachingStarted != nil {
                        Button { briefing(lesson: true) } label: { Label("Class recap", systemImage: "graduationcap") }
                    }
                    Divider()
                    Button { toMark = items.filter { !$0.read } } label: {
                        Label("Mark filtered alerts as read", systemImage: "checkmark.circle")
                    }.disabled(!items.contains { !$0.read })
                } label: { roundIcon("list.bullet.clipboard") }
                .menuStyle(.button).accessibilityLabel("Briefings and inbox actions")
                circle("gearshape", "Notification health and settings") { model.showSetup = true }
            }
        }
    }

    private func briefing(lesson: Bool) {
        model.briefingLesson = lesson
        model.showBriefing = true
    }

    private func roundIcon(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 19, weight: .semibold))
            .frame(width: 44, height: 44).background(style.surface, in: Circle())
            .overlay(Circle().strokeBorder(style.text.opacity(0.10)))
    }

    private func circle(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { roundIcon(icon) }.accessibilityLabel(label)
    }

    private func dashboard(at now: Date) -> some View {
        let entries = model.entries
        let later = entries.filter { $0.isSnoozed(at: now) }.count
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                tile(.unread, entries.filter { !$0.read }.count, "envelope.fill", 0xc7e5ff, 0x203f62)
                tile(.vip, entries.filter(model.preferences.isVIP).count, "star.fill", 0xffdf97, 0x57402a)
                tile(.reply, entries.filter(\.needsReply).count, "arrowshape.turn.up.left.fill", 0xbbeedc, 0x173f3a)
                tile(.saved, entries.filter(\.saved).count, "bookmark.fill", 0xded4ff, 0x453668)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 3) {
                    filterButton(.all)
                    filterButton(.later, count: later)
                }.padding(3).background(style.text.opacity(0.065), in: RoundedRectangle(cornerRadius: 16))
                modeMenu(at: now)
            }
            if model.preferences.isTeaching(at: now), let until = model.preferences.teachingUntil {
                HStack {
                    Label("VIPs only until \(until.formatted(date: .omitted, time: .shortened))", systemImage: "timer")
                    Spacer()
                    Button("End now") { model.endTeaching() }
                        .padding(.horizontal, 10).frame(minHeight: 44)
                        .background(style.surface, in: Capsule())
                }
                .font(nunito(15, "ExtraBold")).padding(.leading, 12).padding(.trailing, 4)
                .background(ink(style.dark ? 0x1e3b5e : 0xd6edff), in: Capsule())
            } else if model.preferences.mode != .all {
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
        .accessibilityLabel("\(tab.title), \(count)")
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

    private func modeMenu(at now: Date) -> some View {
        let current = model.preferences.effectiveMode(at: now)
        return Menu {
            Section("Teaching timer · VIP alerts only") {
                Button("Teach for 60 minutes") { model.startTeaching(minutes: 60) }
                Button("Teach for 90 minutes") { model.startTeaching(minutes: 90) }
                if let until = model.preferences.teachingUntil, until > now {
                    Button("End teaching now") { model.endTeaching() }
                }
                if model.preferences.teachingStarted != nil {
                    Button("Class recap") { briefing(lesson: true) }
                }
            }
            Section(model.preferences.isTeaching(at: now) ? "End timer and switch mode" : "Show banners for") {
                ForEach(InboxMode.allCases, id: \.self) { mode in
                    Button { model.setMode(mode) } label: {
                        if !model.preferences.isTeaching(at: now) && current == mode { Label(mode.label, systemImage: "checkmark") }
                        else { Text(mode.label) }
                        if mode != .all {
                            Text(Source.allCases.filter(mode.allows).map(\.name).joined(separator: ", ") + " + VIPs")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: current == .all ? "bell" : "bell.badge.fill")
                Text(current.label).font(nunito(15, "ExtraBold")).lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 49)
            .background(style.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(style.text.opacity(0.1)))
        }
        .menuStyle(.button)
        .accessibilityLabel("Alert mode and teaching timer, \(current.label)")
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
        if priorityActive { return .priority }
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
        InboxCard(entry: item, style: style, expanded: expanded == item.id, showDay: priorityActive || byApp || filter == .later,
                  vip: model.preferences.isVIP(item), sleeping: item.isSnoozed(at: now),
                  threadCount: threadCount, threadOpen: threadOpen,
                  category: model.preferences.category(for: item),
                  mutedUntil: model.preferences.mutes[item.conversationKey].flatMap { $0 > now ? $0 : nil },
                  reply: { model.toggleReply(item) },
                  categorise: { model.setCategory($0, for: item) },
                  mute: { model.mute(item, until: $0) },
                  readThread: { dismissed = nil; model.markConversationRead(item) },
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
                Button(item.needsReply ? "Done" : "Needs a reply", systemImage: item.needsReply ? "checkmark" : "arrowshape.turn.up.left") {
                    model.toggleReply(item)
                }.tint(.teal)
                Button(item.read ? "Mark unread" : "Mark read", systemImage: item.read ? "envelope" : "envelope.open") {
                    model.toggleRead(item)
                }.tint(.blue)
            }
            #endif
    }

    private func chooseOrder(app: Bool, priority: Bool) {
        byApp = app
        prioritised = priority
        folded.removeAll()
        opened.removeAll()
        expanded = nil
    }

    private var controls: some View {
        Menu {
            Button("By date") { chooseOrder(app: false, priority: false) }
            Button("By app") { chooseOrder(app: true, priority: false) }
            if filter != .later {
                Button { chooseOrder(app: false, priority: true) } label: {
                    Label("Smart order", systemImage: "sparkles")
                    Text("Rank conversations on this iPhone")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: priorityActive ? "sparkles" : "arrow.up.arrow.down")
                Text(priorityActive ? "Smart order" : (byApp ? "By app" : "By date"))
                Image(systemName: "chevron.down").font(.caption.bold())
            }.font(nunito(15, "ExtraBold")).foregroundStyle(style.secondary).frame(minHeight: 44)
        }.menuStyle(.button).accessibilityHint("Change inbox order")
    }

    @ViewBuilder private var empty: some View {
        let first = model.entries.isEmpty && !searching && filter == .all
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
                Text("Saved alerts and those needing a reply stay here until you clear them.")
                    .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
            } else {
                Image(systemName: searching ? "magnifyingglass" : filter == .saved ? "bookmark" : "checkmark.circle")
                    .font(.largeTitle).foregroundStyle(style.secondary)
                Text(searching ? "No matching alerts" : filter == .unread ? "All caught up" : "Nothing here yet")
                    .font(nunito(23, "Black"))
                if !searching { Text(filter.hint).font(nunito(16)).foregroundStyle(style.secondary) }
                Button("Show all notifications") { resetFilters() }.font(nunito(16, "ExtraBold"))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(style.surface, in: Capsule())
            }
        }.multilineTextAlignment(.center)
    }

    @ViewBuilder private var undoBar: some View {
        if dismissed == nil && model.undoReadCount > 0 {
            HStack {
                Text("\(model.undoReadCount) marked as read").font(nunito(16))
                Spacer()
                Button("Undo") { model.undoConversation() }
                    .font(nunito(16, "Black")).frame(minWidth: 52, minHeight: 44)
            }
            .foregroundStyle(style.onSelected).padding(.horizontal, 18).padding(.vertical, 4)
            .background(style.selected, in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 16)
        } else if let dismissed {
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
        if expanded != item.id { model.markRead([item]) }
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
        showingSearchOptions = false
        search = AlertSearch()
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
    let category: InboxCategory
    let mutedUntil: Date?
    let reply: () -> Void
    let categorise: (InboxCategory?) -> Void
    let mute: (Date?) -> Void
    let readThread: () -> Void
    let toggle: () -> Void
    let save: () -> Void
    let mark: () -> Void
    let open: () -> Void
    let remove: () -> Void
    let star: () -> Void
    let snooze: (Date?) -> Void
    let toggleThread: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var tags: some View {
        let hue = category.appearance
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            Menu {
                Section("Category for this conversation") {
                    Button("Automatic") { categorise(nil) }
                    ForEach(InboxCategory.allCases, id: \.self) { choice in
                        Button { categorise(choice) } label: {
                            Label(choice.label, systemImage: choice.appearance.symbol)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: hue.symbol)
                    Text(category.label).lineLimit(1).minimumScaleFactor(0.75)
                    if entry.canVIP { Image(systemName: "chevron.down").font(.caption2.bold()) }
                }
                .foregroundStyle(ink(style.dark ? hue.start : hue.accent))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(style.surface, in: Capsule()).frame(minHeight: 44)
            }.menuStyle(.button).disabled(!entry.canVIP).layoutPriority(1)
            if entry.needsReply {
                ViewThatFits(in: .horizontal) {
                    Label("To reply", systemImage: "arrowshape.turn.up.left.fill")
                    Image(systemName: "arrowshape.turn.up.left.fill")
                }.accessibilityLabel("Needs a reply")
            }
            if let mutedUntil {
                Image(systemName: "bell.slash.fill")
                    .accessibilityLabel("Muted until \(mutedUntil.formatted())")
            }
        }
        .font(nunito(14, "ExtraBold", relativeTo: .footnote))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14)
    }

    private var conversationMenu: some View {
        Menu {
            Button("Mark whole conversation read", action: readThread)
            if let mutedUntil {
                Button("Unmute now") { mute(nil) }
                Text("Muted until \(mutedUntil.formatted(date: .abbreviated, time: .shortened))")
            }
            Section("Mute this conversation") {
                Button("For 1 hour") { mute(Date().addingTimeInterval(3600)) }
                Button("For 8 hours") { mute(Date().addingTimeInterval(8 * 3600)) }
                Button("For 24 hours") { mute(Date().addingTimeInterval(24 * 3600)) }
            }
        } label: {
            Label("Conversation", systemImage: "ellipsis.circle")
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(style.surface, in: RoundedRectangle(cornerRadius: 14))
        }.menuStyle(.button)
    }

    private var summary: Text {
        let title = entry.title == entry.source.name ? "" : entry.title
        let detail = entry.subtitle == entry.title ? "" : entry.subtitle
        let subject = [title, detail].filter { !$0.isEmpty }.joined(separator: " · ")
        if subject.isEmpty { return Text(entry.body.isEmpty ? "New notification" : entry.body) }
        let lead = Text(subject).font(nunito(16, "ExtraBold"))
        if entry.body.isEmpty || entry.body == subject { return lead }
        let message = Text(entry.body)
        return expanded ? Text("\(lead)\n\(message)") : Text("\(lead) · \(message)")
    }

    var body: some View {
        let palette = category.appearance
        let tint = ink(style.dark ? palette.start : palette.accent)
        let start = ink(style.dark ? palette.shadow : palette.start)
        let end = ink(style.dark ? 0x242c42 : palette.end)
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        VStack(spacing: 0) {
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
                        if sleeping, let date = entry.snoozedUntil {
                            Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                                .font(nunito(14, "ExtraBold", relativeTo: .footnote))
                        }
                        if typeSize.isAccessibilitySize || (sleeping && expanded) || (showDay && !sleeping) {
                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                .font(nunito(14, relativeTo: .footnote)).foregroundStyle(style.secondary)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .accessibilityHint(expanded ? "Collapse notification" : "Show details and mark this preview read")
            HStack(spacing: 4) {
                tags
                Button(action: save) {
                    Image(systemName: entry.saved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(entry.saved ? style.selected : style.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(entry.saved ? "Remove bookmark" : "Save notification")
            }.padding(.trailing, 5).padding(.bottom, 4)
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
                        Button(action: reply) {
                            Label(entry.needsReply ? "Reply done" : "Needs a reply", systemImage: entry.needsReply ? "checkmark.circle" : "arrowshape.turn.up.left")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(style.surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                        if entry.canVIP { conversationMenu }
                    }
                    HStack(spacing: 5) {
                        if entry.canVIP {
                            Button(action: star) {
                                Label(vip ? "VIP" : "Make VIP", systemImage: vip ? "star.fill" : "star")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityLabel(vip ? "Remove conversation from VIPs" : "Mark conversation as VIP")
                            .accessibilityHint("VIPs show banners in every mode unless muted")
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
