import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

// The Mac smoke test runs with Command Line Tools and no simulator plug-ins.
private typealias SetupState<T> = SwiftUI.State<T>

struct SetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @AppStorage(Delivery.captureKey) private var enabled = false
    @SetupState private var permission = UNAuthorizationStatus.notDetermined
    @SetupState private var selection: Source = .telegram
    @SetupState private var message = ""
    @SetupState private var checking = false
    @SetupState private var samples = Set<Source>()
    @SetupState private var queued = Set<Source>()
    @SetupState private var live = [Source: Int]()
    @SetupState private var destinations = [String]()
    @SetupState private var preview = ""
    @SetupState private var activeSection = 0

    private var allowed: Bool { permission == .authorized || permission == .provisional }
    private let accent = Color(red: 0.05, green: 0.46, blue: 0.43)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusCard
                    Picker("Alert setup", selection: $activeSection) {
                        Text("Test alerts").tag(0)
                        Text("Shortcuts").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if activeSection == 0 {
                        testSection
                    } else {
                        shortcutsSection
                    }
                }
                .padding(20)
            }
            .background(LinearGradient(colors: [Color.mint.opacity(0.10), Color.orange.opacity(0.05)], startPoint: .top, endPoint: .bottom))
            .navigationTitle("Alert setup")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await check() }
            .onChange(of: phase) { _, value in
                if value == .active { Task { await check() } }
            }
        }
        .tint(accent)
        .font(.custom("Nunito-Bold", size: 16, relativeTo: .body))
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image("bell").resizable().scaledToFit().frame(width: 62, height: 62)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("A-Worthy Inbox").font(.custom("Nunito-Black", size: 22, relativeTo: .title2))
                    Text(allowed ? "Alerts allowed" : "Permission needed")
                        .foregroundStyle(.secondary)
                }
            }
            if allowed {
                Text(destinations.isEmpty ? "No visible alert locations selected" : destinations.joined(separator: " · "))
                    .font(.custom("Nunito-ExtraBold", size: 15, relativeTo: .subheadline))
                Text(preview).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Allow alerts to try the mascot on your Lock Screen. Tests use sample text and leave your existing alerts alone.")
            }
            if permission == .notDetermined {
                Button("Allow notifications") {
                    Task {
                        do {
                            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                        } catch { message = "Couldn’t request notification access. Try Settings." }
                        await check()
                    }
                }.buttonStyle(.borderedProminent)
            } else {
                #if os(iOS)
                Button("Notification settings", systemImage: "gearshape") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                #endif
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(selection.rawValue).resizable().scaledToFit().frame(width: 44, height: 44)
                Picker("Test app", selection: $selection) {
                    ForEach(Source.allCases, id: \.self) { source in Text(source.name).tag(source) }
                }.pickerStyle(.menu).labelsHidden()
                Spacer()
                Button("Test one") { schedule([selection]) }
                    .buttonStyle(.borderedProminent).disabled(!allowed || checking)
            }
            Button {
                schedule(Source.allCases)
            } label: {
                Label("Test all \(Source.allCases.count) apps", systemImage: "bell.badge")
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
            }.buttonStyle(.bordered).disabled(!allowed || checking)
            Text(message.isEmpty ? "Lock your phone within 8 seconds. Test alerts arrive silently, 5 seconds apart. They stay out of the inbox." : message)
                .foregroundStyle(.secondary).font(.subheadline)
            Divider()
            HStack {
                Text("Delivery check").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await check() } }
            }
            ForEach(Source.allCases, id: \.self) { source in
                HStack(spacing: 10) {
                    Image(source.rawValue).resizable().scaledToFit().frame(width: 34, height: 34)
                    VStack(alignment: .leading) {
                        Text(source.name)
                        Text("\(live[source, default: 0]) in inbox").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if samples.contains(source) {
                        Label("Delivered", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                    } else {
                        Text(queued.contains(source) ? "Queued" : "No sample").foregroundStyle(.secondary)
                    }
                }.accessibilityElement(children: .combine)
            }
            Text("Delivered means the sample and its matching mascot are in Notification Centre. Inbox counts show imports from Shortcuts.").font(.footnote).foregroundStyle(.secondary)
            Button("Clear test alerts") {
                Delivery.clearSamples()
                message = "Test alerts cleared. Inbox items are unchanged."
                Task { await check() }
            }.disabled(queued.isEmpty && samples.isEmpty)
        }
    }

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Accept previews from Shortcuts", isOn: $enabled)
                .font(.custom("Nunito-ExtraBold", size: 17, relativeTo: .headline))
            Text("Only the listed apps are accepted. This phone stores preview text locally for seven days, including saved items. The action can run while locked after the first unlock.")
            Divider()
            Text("Connect one app first").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
            Text("Start with a test alert. In Shortcuts, pass the same text used by A-Worthy Previews to Add to A-Worthy Inbox.")
            Text("Bundle ID|AW2|Title|AW2|Subtitle|AW2|Body")
                .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            Text("Use the four variables from the notification. Keep the separators even when a field is empty.")
            Text("Your free build lasts seven days. Keep Scriptable available as a backup. Two active senders can produce duplicate alerts.")
                .foregroundStyle(.secondary)
        }
    }

    private func schedule(_ sources: [Source]) {
        checking = true
        Task {
            defer { checking = false }
            do {
                try await Delivery.test(sources)
                let first = Int(Delivery.sampleDelay(0))
                let last = Int(Delivery.sampleDelay(sources.count - 1))
                message = sources.count == 1 ? "Lock now. Your sample arrives in \(first) seconds." :
                    "Lock now. \(sources.count) samples start in \(first) seconds. The last arrives in \(last) seconds."
            } catch { message = "Some samples couldn’t be scheduled. Check notification access." }
            await check()
        }
    }

    @MainActor private func check() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        permission = settings.authorizationStatus
        var locations = [String]()
        if settings.lockScreenSetting == .enabled { locations.append("Lock Screen") }
        if settings.notificationCenterSetting == .enabled { locations.append("Notification Centre") }
        if settings.alertSetting == .enabled { locations.append("Banners") }
        preview = switch settings.showPreviewsSetting {
        case .always: "Previews are visible while locked. Choose When Unlocked for privacy."
        case .whenAuthenticated: "Preview text appears after you unlock."
        case .never: "Your preview text is hidden."
        @unknown default: "Check preview visibility in Settings."
        }
        destinations = locations
        let pending = await center.pendingNotificationRequests()
        let shown = await center.deliveredNotifications()
        queued = Set(Source.allCases.filter { source in
            guard let sample = try? Banner.sample(source) else { return false }
            return pending.contains { sample.matches($0) }
        })
        samples = Set(Source.allCases.filter { source in
            guard let sample = try? Banner.sample(source) else { return false }
            return shown.contains { sample.matches($0.request) }
        })
        do {
            let rows = try await InboxStore.shared.load()
            live = Dictionary(grouping: rows, by: \.source).mapValues(\.count)
        } catch {
            message = "Unlock your phone and refresh to load inbox counts."
        }
    }
}
