import SwiftUI
import WidgetKit
import UIKit

private struct LauncherEntry: TimelineEntry {
    let date = Date()
    let snapshot: CountSnapshot?
}

private struct LauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry {
        LauncherEntry(snapshot: CountSnapshot(["telegram": 4, "whatsapp": 3, "mail": 2]))
    }

    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current(context))
    }

    private func current(_ context: Context) -> LauncherEntry {
        let home = context.family == .systemSmall || context.family == .systemMedium
        return LauncherEntry(snapshot: home ? CountSnapshot.read() : nil)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        let entry = current(context)
        let home = context.family == .systemSmall || context.family == .systemMedium
        completion(Timeline(entries: [entry], policy: home ? .after(Date().addingTimeInterval(1800)) : .never))
    }
}

private struct LauncherView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LauncherEntry
    private var home: Bool { family == .systemSmall || family == .systemMedium }
    private var mascot: some View {
        Image("bell").resizable().scaledToFit().accessibilityHidden(true)
    }

    private func chip(_ key: String, _ number: Int) -> some View {
        HStack(spacing: 4) {
            if let url = Bundle.main.url(forResource: key, withExtension: "png", subdirectory: "NotificationArt"),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit().frame(width: 23, height: 23)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Text(String(key.prefix(2)).uppercased()).font(.caption2)
            }
            Text(number.formatted()).font(.custom("Nunito-Black", fixedSize: 15))
                .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 5).padding(.vertical, 3)
        .background(.background.opacity(0.66), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(key), \(number) unread")
    }

    @ViewBuilder private var homeView: some View {
        if let snapshot = entry.snapshot {
            let small = family == .systemSmall
            let ordered = CountSnapshot.sources.sorted {
                snapshot.counts[$0, default: 0] > snapshot.counts[$1, default: 0]
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    mascot.frame(width: 26, height: 26)
                    Text("\(snapshot.total) unread").font(.custom("Nunito-Black", fixedSize: 17))
                        .lineLimit(1).minimumScaleFactor(0.68)
                    if !small {
                        Spacer()
                        Text("A-Worthy Inbox").font(.custom("Nunito-ExtraBold", fixedSize: 13))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if snapshot.total == 0 {
                    Text("All caught up").font(.custom("Nunito-ExtraBold", fixedSize: 16))
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: small ? 2 : 3), spacing: 4) {
                        ForEach(Array(ordered.prefix(small ? 4 : 9)), id: \.self) { key in
                            chip(key, snapshot.counts[key, default: 0])
                        }
                    }
                }
            }.privacySensitive()
        } else {
            VStack {
                mascot.frame(width: 46, height: 46)
                Text("Open Inbox to refresh").font(.custom("Nunito-ExtraBold", fixedSize: 14))
                    .multilineTextAlignment(.center)
            }
        }
    }

    var body: some View {
        Group {
            if home {
                homeView
            } else {
                HStack(spacing: 5) {
                    mascot.frame(width: family == .accessoryCircular ? 36 : 40, height: 40)
                    if family != .accessoryCircular {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("A-Worthy").font(.system(.subheadline, design: .rounded, weight: .bold))
                            Text("Inbox").font(.system(.title3, design: .rounded, weight: .heavy))
                        }.lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Open A-Worthy Inbox")
            }
        }
        .containerBackground(for: .widget) {
            if home {
                LinearGradient(colors: [.mint.opacity(0.22), .blue.opacity(0.10), .purple.opacity(0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else { Color.clear }
        }
    }
}

@main
struct InboxWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CountSnapshot.kind, provider: LauncherProvider()) { entry in
            LauncherView(entry: entry)
        }
        .configurationDisplayName("A-Worthy Inbox")
        .description("See unread counts by app on the Home Screen. Open Inbox from the Lock Screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .systemSmall, .systemMedium])
    }
}
