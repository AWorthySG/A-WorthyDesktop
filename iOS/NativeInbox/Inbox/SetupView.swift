import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

// The Mac smoke test runs with Command Line Tools and no simulator plug-ins.
private typealias SetupState<T> = SwiftUI.State<T>

struct SetupView: View {
    @ObservedObject var model: InboxModel = .shared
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
    @SetupState private var receipts = [Source: InboxHealth.Receipt]()
    @SetupState private var latest = [Source: Date]()
    @SetupState private var countFailed = false
    @SetupState private var reminderScheduled = false
    @SetupState private var badges = false
    @SetupState private var badgeRequestFailed = false
    @SetupState private var requestingBadges = false
    @SetupState private var refreshID = 0
    @SetupState private var destinations = [String]()
    @SetupState private var preview = ""
    @SetupState private var activeSection = 0

    private var allowed: Bool { permission == .authorized || permission == .provisional }
    @Environment(\.colorScheme) private var colorScheme
    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.36, green: 0.85, blue: 0.74) : Color(red: 0.05, green: 0.43, blue: 0.39)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusCard
                    Picker("Alert setup", selection: $activeSection) {
                        Text("Health").tag(0)
                        Text("Tests").tag(1)
                        Text("Shortcuts").tag(2)
                    }
                    .pickerStyle(.segmented)
                    switch activeSection {
                    case 0: healthSection
                    case 1: testSection
                    default: shortcutsSection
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
            .refreshable { await check() }
            .onReceive(NotificationCenter.default.publisher(for: InboxHealth.changed).receive(on: RunLoop.main)) { _ in
                refreshID += 1
            }
            .task(id: refreshID) {
                guard refreshID > 0 else { return }
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                await updateImports()
            }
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
                if !badges {
                    Text(badgeRequestFailed
                         ? "Check Badges in Notification settings to show the unread count."
                         : "Show the unread count on the A-Worthy Inbox icon.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !badgeRequestFailed {
                        Button("Enable badges", systemImage: "app.badge") {
                            Task { await requestAlerts() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(requestingBadges)
                    }
                }
            } else {
                Text("Allow alerts to try the mascot on your Lock Screen. Tests use sample text and leave your existing alerts alone.")
            }
            if permission == .notDetermined {
                Button("Allow notifications") {
                    Task { await requestAlerts() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(requestingBadges)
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

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 15) {
            renewal
            HStack {
                Text("Live imports").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await check() } }
            }
            if !enabled {
                Label("Forwarding is off. Turn on Accept previews under Shortcuts.", systemImage: "pause.circle")
            }
            Text("Each row shows the latest preview received from Shortcuts. A banner request means iOS accepted it. Focus and preview settings can still hide it.")
                .font(.subheadline).foregroundStyle(.secondary)
            if let failure = receipts.compactMapValues(\.lastFailure).max(by: { $0.value < $1.value }) {
                Label("Last banner failure · \(failure.key.name) · \(stamp(failure.value)). Check notification settings and run a sample under Tests.",
                      systemImage: "exclamationmark.triangle")
                    .font(.subheadline).padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            if countFailed {
                Text("Unlock your phone and refresh to load inbox counts.").foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(Source.allCases, id: \.self) { source in
                    if source != Source.allCases.first { Divider() }
                    sourceHealth(source)
                }
            }
            .padding(.horizontal, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            Text("Counts show the previews still in this inbox. The last import time stays visible after dismissal. Test alerts never count as imports.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func stamp(_ value: Date) -> String {
        value.formatted(date: .abbreviated, time: .shortened)
    }

    private func sourceHealth(_ source: Source) -> some View {
        let receipt = receipts[source]
        return HStack(spacing: 12) {
            Image(source.rawValue).resizable().scaledToFit().frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(source.name).font(.custom("Nunito-ExtraBold", size: 17, relativeTo: .body))
                    Spacer()
                    if !countFailed {
                        Text("\(live[source, default: 0]) in inbox")
                            .font(.custom("Nunito-Bold", size: 14, relativeTo: .subheadline))
                            .foregroundStyle(.secondary)
                    }
                }
                if let receipt {
                    Text(stamp(receipt.date)).foregroundStyle(.secondary)
                    switch receipt.outcome {
                    case .imported: Label("Imported", systemImage: "tray.and.arrow.down")
                    case .requested: Label("Banner requested", systemImage: "bell.badge").foregroundStyle(accent)
                    case .held: Label("Held by mode", systemImage: "bell.slash")
                    case .failed: Label("Imported · banner failed", systemImage: "exclamationmark.triangle")
                    }
                } else if let date = latest[source], !countFailed {
                    Text(stamp(date)).foregroundStyle(.secondary)
                    Text("Before banner tracking").foregroundStyle(.secondary)
                } else {
                    Text("No import recorded").foregroundStyle(.secondary)
                }
            }
            .font(.custom("Nunito-Bold", size: 15, relativeTo: .subheadline))
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var renewal: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Build renewal", systemImage: "calendar.badge.clock")
                .font(.custom("Nunito-ExtraBold", size: 18, relativeTo: .headline))
            if let expiry = InboxHealth.expiry {
                Text("Expires \(stamp(expiry))")
                let reminder = InboxHealth.reminderDate(for: expiry)
                if reminder <= Date() {
                    Text("Renew now from Xcode on your Mac. Keep the same app ID and team to preserve this inbox.")
                        .font(.custom("Nunito-ExtraBold", size: 16, relativeTo: .body))
                } else if reminderScheduled && allowed {
                    Text("Reminder scheduled for \(stamp(reminder))").foregroundStyle(.secondary)
                } else {
                    Text(allowed ? "Reminder unavailable. Refresh to try again." : "Allow notifications to get a reminder 48 hours before expiry.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No signing expiry found. Check your build in Xcode.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 18))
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
                    }
                    Spacer()
                    if samples.contains(source) {
                        Label("Delivered", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                    } else {
                        Text(queued.contains(source) ? "Queued" : "No sample").foregroundStyle(.secondary)
                    }
                }.accessibilityElement(children: .combine)
            }
            Text("Delivered means the sample and its matching mascot are in Notification Centre. Check Health for real imports from Shortcuts.").font(.footnote).foregroundStyle(.secondary)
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
            Text("Only the listed apps are accepted. The action can run while locked after the first unlock. Unsaved previews usually expire after seven days. Saved previews stay on this phone until you unsave or dismiss them.")
            Text("Choose All alerts on the dashboard to let every app through. Other modes keep lower-priority previews in the inbox without a banner. These controls affect only A-Worthy alerts.")
            Divider()
            Text("VIP conversations").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
            Text("Star a conversation in the inbox to let it through every mode. A VIP rule matches the same app and notification title, even after previews expire.").foregroundStyle(.secondary)
            ForEach(model.preferences.vipKeys.sorted(), id: \.self) { key in
                HStack {
                    Text(InboxPreferences.vipLabel(key)).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Remove") { model.removeVIP(key) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Remove \(InboxPreferences.vipLabel(key)) from VIPs")
                }
            }
            Divider()
            Text("Connect one app first").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
            Text("Start with a test alert. In Shortcuts, pass the same text used by A-Worthy Previews to Add to A-Worthy Inbox.")
            Text("Bundle ID|AW2|Title|AW2|Subtitle|AW2|Body")
                .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            Text("Use the four variables from the notification. Keep the separators even when a field is empty.")
            Text("Check Health for this build’s expiry. Use only one forwarding action for each app to avoid duplicate alerts.")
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

    // Existing 1.x installs requested only alerts. Ask for badge access on
    // an explicit tap, then check the actual setting before reporting success.
    @MainActor private func requestAlerts() async {
        guard !requestingBadges else { return }
        requestingBadges = true
        defer { requestingBadges = false }
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge])
        } catch {
            message = "Couldn’t request notification access. Try Settings."
        }
        await check()
        badgeRequestFailed = !badges
        if badges { await Delivery.updateBadge() }
    }

    @MainActor private func check() async {
        await InboxHealth.renewIfNeeded()
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        permission = settings.authorizationStatus
        var locations = [String]()
        if settings.lockScreenSetting == .enabled { locations.append("Lock Screen") }
        if settings.notificationCenterSetting == .enabled { locations.append("Notification Centre") }
        if settings.alertSetting == .enabled { locations.append("Banners") }
        badges = settings.badgeSetting == .enabled
        if badges { locations.append("Badges") }
        preview = switch settings.showPreviewsSetting {
        case .always: "Previews are visible while locked. Choose When Unlocked for privacy."
        case .whenAuthenticated: "Preview text appears after you unlock."
        case .never: "Your preview text is hidden."
        @unknown default: "Check preview visibility in Settings."
        }
        destinations = locations
        let pending = await center.pendingNotificationRequests()
        reminderScheduled = InboxHealth.expiry.map { expiry in
            pending.contains { InboxHealth.matches($0, expiry: expiry) }
        } ?? false
        let shown = await center.deliveredNotifications()
        queued = Set(Source.allCases.filter { source in
            guard let sample = try? Banner.sample(source) else { return false }
            return pending.contains { sample.matches($0) }
        })
        samples = Set(Source.allCases.filter { source in
            guard let sample = try? Banner.sample(source) else { return false }
            return shown.contains { sample.matches($0.request) }
        })
        await updateImports()
    }

    @MainActor private func updateImports() async {
        do {
            let rows = try await InboxStore.shared.load()
            guard !Task.isCancelled else { return }
            let groups = Dictionary(grouping: rows, by: \.source)
            live = groups.mapValues(\.count)
            latest = groups.compactMapValues { $0.first?.date }
            countFailed = false
        } catch {
            countFailed = true
        }
        receipts = Dictionary(uniqueKeysWithValues: Source.allCases.compactMap { source in
            InboxHealth.receipt(source).map { (source, $0) }
        })
    }
}
