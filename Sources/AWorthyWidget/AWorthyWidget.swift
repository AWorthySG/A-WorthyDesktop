import AppKit
import DesktopCore
import DesktopPresentation
import SwiftUI
import WidgetKit

struct ThemeEntry: TimelineEntry {
    let date: Date
    let theme: WidgetTheme
}

struct ThemeProvider: TimelineProvider {
    func placeholder(in context: Context) -> ThemeEntry { entry }
    func getSnapshot(in context: Context, completion: @escaping (ThemeEntry) -> Void) {
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ThemeEntry>) -> Void) {
        let current = entry
        completion(Timeline(entries: [current], policy: .after(current.date.addingTimeInterval(3600))))
    }

    private var entry: ThemeEntry { ThemeEntry(date: Date(), theme: WidgetThemeBridge.current()) }
}

struct ThemeWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: ThemeEntry

    var body: some View {
        let style = entry.theme.style(for: scheme)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let url = Bundle.main.url(forResource: "Mascot", withExtension: "png"),
                   let mascot = NSImage(contentsOf: url) {
                    Image(nsImage: mascot).resizable().scaledToFit()
                        .frame(width: 26, height: 26)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "sparkle").widgetAccentable()
                }
                Text("A-Worthy").font(DesktopTypography.font(12, weight: 850))
            }
            .foregroundStyle(renderingMode == .fullColor ? style.color("accent-ink") : .primary)
            Spacer(minLength: 4)
            Text(entry.theme.name)
                .font(DesktopTypography.font(20, weight: 900))
                .foregroundStyle(renderingMode == .fullColor ? style.color("text") : .primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text(style.appearance == .dark ? "Dark appearance" : "Light appearance")
                .font(DesktopTypography.font(12, weight: 650))
                .foregroundStyle(renderingMode == .fullColor ? style.color("text-sec") : .secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { style.color("bg") }
        .widgetURL(URL(string: "aworthydesktop://themes"))
    }
}

struct AWorthyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetThemeBridge.kind, provider: ThemeProvider()) {
            ThemeWidgetView(entry: $0)
        }
        .configurationDisplayName("A-Worthy Theme")
        .description("See your A-Worthy desktop appearance at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayEntry: TimelineEntry {
    let date: Date
    let agenda: AgendaSnapshot?
    let theme: WidgetTheme
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: Date(), agenda: AgendaSnapshot(), theme: WidgetThemeBridge.current())
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(TodayEntry(date: Date(), agenda: AgendaBridge.current(), theme: WidgetThemeBridge.current()))
    }

    /// One entry every 15 minutes for 4 hours keeps the countdown current. The app also reloads the
    /// timeline whenever Calendar or Reminders change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let agenda = AgendaBridge.current(), theme = WidgetThemeBridge.current(), now = Date()
        let entries = (0..<16).map { step in
            TodayEntry(date: now.addingTimeInterval(Double(step) * 900), agenda: agenda, theme: theme)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct TodayWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        let style = entry.theme.style(for: scheme)
        VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(DesktopTypography.font(13, weight: 900))
                .foregroundStyle(style.color("accent-ink"))
            if let agenda = entry.agenda {
                if let next = agenda.nextEvent(at: entry.date) {
                    Text(next.title).font(DesktopTypography.font(16, weight: 900)).lineLimit(2)
                    Text(AgendaSnapshot.countdown(to: next, at: entry.date))
                        .font(DesktopTypography.font(12, weight: 800))
                        .foregroundStyle(style.color("text-sec"))
                } else {
                    Text("No more lessons today").font(DesktopTypography.font(14, weight: 850))
                }
                let tasks = agenda.todayTasks(at: entry.date, limit: family == .systemSmall ? 2 : 4)
                if !tasks.isEmpty {
                    Divider()
                    ForEach(Array(tasks.enumerated()), id: \.offset) { _, task in
                        Label(task.title, systemImage: "circle")
                            .font(DesktopTypography.font(12, weight: 700))
                            .lineLimit(1)
                    }
                }
            } else {
                Text("Turn on Today in A-Worthy Desktop › Companion. Sharing with this widget needs a signed build with an App Group.")
                    .font(DesktopTypography.font(12, weight: 700))
                    .foregroundStyle(style.color("text-sec"))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(style.color("text"))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { style.color("bg") }
        .widgetURL(URL(string: "aworthydesktop://themes"))
    }
}

struct AWorthyTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AgendaBridge.kind, provider: TodayProvider()) {
            TodayWidgetView(entry: $0)
        }
        .configurationDisplayName("A-Worthy Today")
        .description("Your next lesson and today’s reminders.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NextLessonProvider: TimelineProvider {
    static let kind = AgendaBridge.nextLessonKind

    func placeholder(in context: Context) -> TodayEntry {
        let start = Date().addingTimeInterval(20 * 60)
        let sample = AgendaSnapshot(events: [AgendaEvent(title: "Sec 4 A-Math", start: start, end: start + 3600,
                                                         joinURL: URL(string: "https://zoom.us/j/1"))])
        return TodayEntry(date: Date(), agenda: sample, theme: WidgetThemeBridge.current())
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview && AgendaBridge.current() == nil ? placeholder(in: context)
                   : TodayEntry(date: Date(), agenda: AgendaBridge.current(), theme: WidgetThemeBridge.current()))
    }

    /// Redraws when a lesson starts or ends, when Join appears, and every 15 minutes for the countdown.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let agenda = AgendaBridge.current(), theme = WidgetThemeBridge.current()
        let dates = (agenda ?? AgendaSnapshot()).widgetRefreshDates(from: Date())
        completion(Timeline(entries: dates.map { TodayEntry(date: $0, agenda: agenda, theme: theme) }, policy: .atEnd))
    }
}

struct NextLessonView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        let style = entry.theme.style(for: scheme)
        let lesson = entry.agenda?.nextEvent(at: entry.date)
        let join = lesson.flatMap { entry.agenda?.joinableEvent(at: entry.date) == $0 ? $0.joinURL : nil }
        VStack(alignment: .leading, spacing: 5) {
            Label("Next lesson", systemImage: "graduationcap.fill")
                .font(DesktopTypography.font(12, weight: 900))
                .foregroundStyle(style.color("accent-ink"))
            if entry.agenda == nil {
                Text("Turn on Today in A-Worthy Desktop › Companion. Sharing with this widget needs a signed build with an App Group.")
                    .font(DesktopTypography.font(11, weight: 700))
                    .foregroundStyle(style.color("text-sec"))
            } else if let lesson {
                Text(lesson.title)
                    .font(DesktopTypography.font(family == .systemSmall ? 16 : 19, weight: 900))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Text(AgendaSnapshot.countdown(to: lesson, at: entry.date) + " · "
                     + lesson.start.formatted(date: .omitted, time: .shortened) + "–"
                     + lesson.end.formatted(date: .omitted, time: .shortened))
                    .font(DesktopTypography.font(12, weight: 800))
                    .foregroundStyle(style.color("text-sec"))
                    .monospacedDigit()
                Spacer(minLength: 2)
                if family != .systemSmall {
                    HStack(spacing: 8) {
                        if let join {
                            Link(destination: join) {
                                Label("Join", systemImage: "video.fill").widgetButton(style.color("accent"), ink: .white)
                            }
                        }
                        if let folder = LessonFolderLink.url(for: lesson) {
                            Link(destination: folder) {
                                Label("Folder", systemImage: "folder.fill").widgetButton(style.color("bg-card"), ink: style.color("text"))
                            }
                        }
                    }
                } else if join != nil {
                    Label("Tap to join", systemImage: "video.fill")
                        .font(DesktopTypography.font(11, weight: 900))
                        .foregroundStyle(style.color("accent-ink"))
                }
            } else {
                Spacer(minLength: 0)
                Text("No more lessons today").font(DesktopTypography.font(15, weight: 900))
                Text("Enjoy the rest of your day.")
                    .font(DesktopTypography.font(12, weight: 700))
                    .foregroundStyle(style.color("text-sec"))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(style.color("text"))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { style.color("bg") }
        // The small size has a single tap target: Join when it is offered, otherwise the lesson folder.
        .widgetURL(join ?? lesson.flatMap(LessonFolderLink.url(for:)) ?? URL(string: "aworthydesktop://themes"))
    }
}

private extension View {
    func widgetButton(_ fill: Color, ink: Color) -> some View {
        font(DesktopTypography.font(12, weight: 900))
            .foregroundStyle(ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(fill, in: Capsule())
    }
}

struct AWorthyNextLessonWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NextLessonProvider.kind, provider: NextLessonProvider()) {
            NextLessonView(entry: $0)
        }
        .configurationDisplayName("A-Worthy Next Lesson")
        .description("Countdown to your next lesson, with Join and the student’s folder.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct AWorthyWidgets: WidgetBundle {
    var body: some Widget {
        AWorthyWidget()
        AWorthyTodayWidget()
        AWorthyNextLessonWidget()
    }
}
