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

@main
struct AWorthyWidgets: WidgetBundle {
    var body: some Widget {
        AWorthyWidget()
        AWorthyTodayWidget()
    }
}
