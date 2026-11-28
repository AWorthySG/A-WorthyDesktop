import AppKit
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

@main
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
