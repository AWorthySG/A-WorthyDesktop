import SwiftUI

private typealias BriefingState<Value> = SwiftUI.State<Value>

// Build both the totals and the review list from the same retained inbox rows.
// A lesson can cross midnight. Today always starts at midnight in local time.
struct BriefingSnapshot {
    let entries: [InboxEntry]
    let start: Date?
    let end: Date?
    let categories: [InboxCategory: Int]

    init(entries: [InboxEntry], preferences: InboxPreferences, lesson: Bool, now: Date,
         calendar: Calendar = .current) {
        let from = lesson ? preferences.teachingStarted : calendar.startOfDay(for: now)
        let until = lesson ? preferences.teachingUntil : now
        start = from
        end = until
        if let from, let until, from <= now, from <= until {
            self.entries = entries.filter {
                $0.date >= from && $0.date <= min(now, until)
            }
        } else {
            self.entries = []
        }
        categories = self.entries.reduce(into: [:]) { counts, item in
            counts[preferences.category(for: item), default: 0] += 1
        }
    }
}

struct BriefingView: View {
    @ObservedObject var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @BriefingState private var filter: Filter = .all

    private enum Filter: Equatable {
        case all, unread, replies, saved, category(InboxCategory)

        var label: String {
            switch self {
            case .all: "All alerts"
            case .unread: "Unread"
            case .replies: "Needs reply"
            case .saved: "Saved"
            case .category(let category): category.label
            }
        }
    }

    private var ink: Color {
        scheme == .dark ? .white : Color(red: 0.10, green: 0.17, blue: 0.29)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.everyMinute) { _ in
                    review(at: Date())
                }
            }
            .background(LinearGradient(colors: [.orange.opacity(0.08), .mint.opacity(0.09), .indigo.opacity(0.07)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
            .foregroundStyle(ink)
            .font(.custom("Nunito-Bold", size: 16, relativeTo: .body))
            .navigationTitle("Briefing")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: model.briefingLesson) { filter = .all }
        }
    }

    private func review(at now: Date) -> some View {
        let lesson = model.briefingLesson
        let report = BriefingSnapshot(entries: model.entries, preferences: model.preferences, lesson: lesson, now: now)
        let items = report.entries.filter { matches($0) }
        return LazyVStack(alignment: .leading, spacing: 14) {
            Picker("Review period", selection: $model.briefingLesson) {
                Text("Today").tag(false)
                Text("Lesson recap").tag(true)
            }
            .pickerStyle(.segmented)
            if lesson && (report.start == nil || report.end == nil) {
                empty("No timed lesson yet", "Start a Teaching timer in the inbox. Alerts that arrive during the lesson will appear here.")
            } else {
                overview(report, lesson: lesson, now: now)
                if report.entries.isEmpty {
                    empty("No alerts in this period", "This summary uses alerts still in your inbox.")
                } else {
                    metrics(report.entries)
                    categories(report)
                    HStack {
                        Text("\(filter.label) · \(items.count)")
                            .font(.custom("Nunito-Black", size: 19, relativeTo: .headline))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if filter != .all {
                            Button("Show all") { filter = .all }.frame(minHeight: 44)
                        }
                    }
                    if items.isEmpty {
                        Text("No matching alerts.").foregroundStyle(.secondary)
                    }
                    ForEach(items) { entry in
                        row(entry)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity)
    }

    private func matches(_ item: InboxEntry) -> Bool {
        switch filter {
        case .all: true
        case .unread: !item.read
        case .replies: item.needsReply
        case .saved: item.saved
        case .category(let category): model.preferences.category(for: item) == category
        }
    }

    private func overview(_ report: BriefingSnapshot, lesson: Bool, now: Date) -> some View {
        let count = report.entries.count
        let apps = Set(report.entries.map(\.source)).count
        let active = lesson && (report.end ?? .distantPast) > now
        return HStack(spacing: 12) {
            if !size.isAccessibilitySize {
                Image("bell").resizable().scaledToFit().frame(width: 60, height: 60)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(lesson ? (active ? "Lesson in progress" : "Last lesson") :
                        now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.custom("Nunito-Black", size: 23, relativeTo: .title2))
                    .accessibilityAddTraits(.isHeader)
                if lesson, let from = report.start, let until = report.end {
                    Text(from.formatted(date: .abbreviated, time: .shortened) + " – " +
                         until.formatted(date: Calendar.current.isDate(from, inSameDayAs: until) ? .omitted : .abbreviated, time: .shortened))
                        .font(.custom("Nunito-Bold", size: 14, relativeTo: .subheadline))
                }
                if count > 0 {
                    Text("\(count) \(count == 1 ? "alert" : "alerts") from \(apps) \(apps == 1 ? "app" : "apps")")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.mint.opacity(0.25), .cyan.opacity(0.12)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private func metrics(_ rows: [InboxEntry]) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            metric(.unread, rows.filter { !$0.read }.count, .blue)
            metric(.replies, rows.filter(\.needsReply).count, .orange)
            metric(.saved, rows.filter(\.saved).count, .purple)
        }
    }

    private func metric(_ choice: Filter, _ count: Int, _ colour: Color) -> some View {
        let selected = filter == choice
        let shape = RoundedRectangle(cornerRadius: 16)
        return Button {
            filter = selected ? .all : choice
        } label: {
            VStack(spacing: 2) {
                Text("\(count)").font(.custom("Nunito-Black", size: 25, relativeTo: .title2))
                Text(choice.label).font(.custom("Nunito-ExtraBold", size: 14, relativeTo: .subheadline))
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(colour.opacity(selected ? 0.26 : 0.12), in: shape)
            .overlay(shape.strokeBorder(ink.opacity(selected ? 0.9 : 0.05), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(choice.label), \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func categories(_ report: BriefingSnapshot) -> some View {
        let list = report.categories.keys.sorted { a, b in
            let first = report.categories[a, default: 0], second = report.categories[b, default: 0]
            return first == second ? a.label < b.label : first > second
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(list, id: \.self) { category in
                    let selected = filter == .category(category)
                    Button {
                        filter = selected ? .all : .category(category)
                    } label: {
                        Text("\(category.label) · \(report.categories[category, default: 0])")
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(ink.opacity(selected ? 0.9 : 0.10), lineWidth: selected ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func row(_ item: InboxEntry) -> some View {
        Button {
            dismiss()
            Task { await model.follow(item.id) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(item.source.rawValue).resizable().scaledToFit().frame(width: 39, height: 39)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.source.name)
                        Spacer()
                        Text(item.date, style: .time)
                    }
                    .font(.custom("Nunito-ExtraBold", size: 14, relativeTo: .subheadline))
                    .foregroundStyle(.secondary)
                    if !item.title.isEmpty {
                        Text(item.title).font(.custom("Nunito-Black", size: 17, relativeTo: .headline)).lineLimit(2)
                    }
                    let text = [item.subtitle, item.body].filter { !$0.isEmpty && $0 != item.title }.joined(separator: " · ")
                    if !text.isEmpty { Text(text).lineLimit(2) }
                    let flags = [!item.read ? "Unread" : nil, item.needsReply ? "Needs reply" : nil,
                                 item.saved ? "Saved" : nil].compactMap { $0 }
                    Text(([model.preferences.category(for: item).label] + flags).joined(separator: " · "))
                        .font(.custom("Nunito-ExtraBold", size: 14, relativeTo: .footnote))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.footnote).padding(.top, 4).accessibilityHidden(true)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(.plain)
        .accessibilityHint("Opens this preview in Inbox and marks it as read")
    }

    private func empty(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.custom("Nunito-Black", size: 20, relativeTo: .title3))
            Text(message).foregroundStyle(.secondary)
        }.padding(16)
    }
}
