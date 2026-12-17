import SwiftUI
import WidgetKit

// This launcher has no access to the inbox, message previews or unread counts.
private struct LauncherEntry: TimelineEntry {
    let date = Date()
}

private struct LauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry { LauncherEntry() }

    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
        completion(LauncherEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        completion(Timeline(entries: [LauncherEntry()], policy: .never))
    }
}

private struct LauncherView: View {
    @Environment(\.widgetFamily) private var family

    private var mascot: some View {
        Image("bell")
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }

    var body: some View {
        Group {
            if family == .accessoryCircular {
                mascot.padding(2)
            } else {
                HStack(spacing: 5) {
                    mascot.frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("A-Worthy").font(.system(.subheadline, design: .rounded, weight: .bold))
                        Text("Inbox").font(.system(.title3, design: .rounded, weight: .heavy))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Open A-Worthy Inbox")
        .containerBackground(for: .widget) { Color.clear }
    }
}

@main
struct InboxWidget: Widget {
    var body: some WidgetConfiguration {
        // With no explicit URL, a tap opens the containing app.
        StaticConfiguration(kind: "AWorthyInboxLauncher", provider: LauncherProvider()) { _ in
            LauncherView()
        }
        .configurationDisplayName("A-Worthy Inbox")
        .description("Open your inbox without showing messages on the Lock Screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}
