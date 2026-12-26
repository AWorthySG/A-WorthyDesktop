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
    @SetupState private var clears = [Source: InboxHealth.Clear]()
    @SetupState private var deliveries = [Source: InboxHealth.DeliveryTime]()
    @SetupState private var countFailed = false
    @SetupState private var scheduledSummary = false
    @SetupState private var deliveryLags = [TimeInterval]()
    @SetupState private var reminderScheduled = false
    @SetupState private var badges = false
    @SetupState private var badgeRequestFailed = false
    @SetupState private var requestingBadges = false
    @SetupState private var refreshID = 0
    @SetupState private var destinations = [String]()
    @SetupState private var preview = ""
    @SetupState private var activeSection = 0

    private var allowed: Bool { permission == .authorized || permission == .provisional }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.36, green: 0.85, blue: 0.74) : Color(red: 0.05, green: 0.43, blue: 0.39)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sectionPicker
                    switch activeSection {
                    case 0:
                        statusCard
                        healthSection
                    case 1: rulesSection
                    case 2: testSection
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

    @ViewBuilder private var sectionPicker: some View {
        let picker = Picker("Settings", selection: $activeSection) {
            Text("Health").tag(0)
            Text("Rules").tag(1)
            Text("Tests").tag(2)
            Text("Shortcuts").tag(3)
        }
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu).frame(minHeight: 44)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func panel<Body: View>(_ title: String, _ icon: String, _ colour: Color,
                                   @ViewBuilder contents: () -> Body) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.custom("Nunito-Black", size: 19, relativeTo: .headline))
                .accessibilityAddTraits(.isHeader)
            contents()
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [colour.opacity(0.15), colour.opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
    }

    private func help(_ text: String) -> some View {
        Text(text).font(.custom("Nunito-Bold", size: 15, relativeTo: .subheadline))
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            panel("Private previews", "lock.shield", .indigo) {
                Toggle("Hide names and message text", isOn: Binding(
                    get: { model.preferences.privacy }, set: { model.setPrivacy($0) }))
                help("Keep details inside Inbox. This covers new A-Worthy alerts and upcoming snoozes. Alerts already delivered stay unchanged.")
            }
            panel("Daily briefing", "sun.horizon", .orange) {
                briefToggle(morning: true)
                briefToggle(morning: false)
                help("Tap a reminder to review today’s inbox. Times follow your local clock.")
                Divider()
                Label("Needs reply · 6 pm", systemImage: "arrowshape.turn.up.left")
                help("If any replies are outstanding, Inbox reminds you each day at 6 pm. Clear the flags once you’ve replied.")
                if !allowed { accessHint }
            }
            TimelineView(.everyMinute) { _ in
                let now = Date()
                VStack(alignment: .leading, spacing: 14) {
                    promotionRule(now)
                    muteRules(now)
                }
            }
            panel("Conversation categories", "tag", .blue) {
                help("Assign a category on an alert to apply it to the same app and title. Reset to resume automatic sorting.")
                ForEach(model.preferences.categoryRules.keys.sorted(), id: \.self) { key in
                    if let category = model.preferences.categoryRules[key] {
                        ruleRow(key, detail: category.label, action: "Reset") { model.clearCategory(key) }
                    }
                }
            }
            help("Manage VIP conversations under Shortcuts. These rules change future A-Worthy banners. Original app alerts can still appear with different settings.")
        }
    }

    private var accessHint: some View {
        Button("Check notification access", systemImage: "bell") { activeSection = 0 }
            .buttonStyle(.bordered).frame(minHeight: 44)
    }

    private func briefToggle(morning: Bool) -> some View {
        let selected = morning ? model.preferences.morningBrief : model.preferences.eveningBrief
        return Toggle(morning ? "Morning · 8 am" : "Evening · 8 pm", isOn: Binding(
            get: { selected }, set: { model.setBrief(morning: morning, enabled: $0) }))
            .disabled(!allowed && !selected)
    }

    private func promotionRule(_ now: Date) -> some View {
        panel("Promotions", "megaphone", .pink) {
            help("Keep promotional alerts in Inbox without a banner. VIPs can still get through.")
            if let end = model.preferences.promotionsMutedUntil, end > now {
                Label("Muted until \(stamp(end))", systemImage: "bell.slash")
                Button("Unmute promotions") { model.mutePromotions(until: nil) }
                    .buttonStyle(.bordered).frame(minHeight: 44)
            } else {
                Menu {
                    Button("For 1 hour") { model.mutePromotions(until: Date().addingTimeInterval(3600)) }
                    Button("For 24 hours") { model.mutePromotions(until: Date().addingTimeInterval(86400)) }
                    Button("For 7 days") { model.mutePromotions(until: Date().addingTimeInterval(7 * 86400)) }
                } label: {
                    Label("Mute promotions", systemImage: "bell.slash")
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func muteRules(_ now: Date) -> some View {
        let active = model.preferences.mutes.filter { $0.value > now }
        return panel("Muted conversations", "bell.slash", .mint) {
            if active.isEmpty {
                help("No active mutes. Use the menu on an alert to quiet a conversation.")
            } else {
                help("An individual mute also silences VIP banners from that conversation.")
                ForEach(active.keys.sorted(), id: \.self) { key in
                    if let date = active[key] {
                        ruleRow(key, detail: "Until " + stamp(date), action: "Unmute") { model.clearMute(key) }
                    }
                }
            }
        }
    }

    private func ruleRow(_ key: String, detail: String, action: String,
                         run: @escaping () -> Void) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        let name = InboxPreferences.vipLabel(key)
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                help(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: run)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .accessibilityLabel("\(action) \(name)")
        }
        .padding(.vertical, 4)
    }

    private var sourceSummary: some View {
        let total = Source.allCases.count
        let observed = Set(receipts.keys).union(countFailed ? [] : Array(latest.keys)).count
        return panel("Source check", "waveform.path.ecg", .mint) {
            Label("\(observed) of \(total) apps have sent previews", systemImage: "tray.and.arrow.down")
            Label("\(samples.count) of \(total) samples in Notification Centre", systemImage: "bell.badge")
            help("Live imports come from Shortcuts. Samples only check local alerts. A quiet app may simply have nothing new to send.")
            if observed < total && allowed {
                Button("Try sample alerts") { activeSection = 2 }
                    .buttonStyle(.bordered).frame(minHeight: 44)
            }
        }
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
                if scheduledSummary {
                    Label("Scheduled Summary can delay alerts. Choose immediate delivery for A-Worthy Inbox in Notification settings.",
                          systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                #if os(iOS)
                help("If banners stay on screen, choose Banner Style → Temporary in Notification settings.")
                #endif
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
            sourceSummary
            deliveryTiming
            renewal
            HStack {
                Text("App health").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await check() } }
            }
            if !enabled {
                Label("Forwarding is off. Turn on Accept previews under Shortcuts.", systemImage: "pause.circle")
            }
            help("Last measured shows the most recent delivery we could confirm, even after clearing. Auto-clear counts newly read previews when your app shortcut runs. Zero means it ran with nothing new to clear.")
            help("A mode or rule can hold an alert. A banner request means iOS accepted it. Focus or preview settings can still hide it.")
            if let failure = receipts.filter({ $0.value.outcome == .failed }).compactMapValues(\.lastFailure).max(by: { $0.value < $1.value }) {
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

    private var deliveryTiming: some View {
        panel("Delivery timing", "timer", .mint) {
            if countFailed {
                help("Unlock and refresh to check delivery times.")
            } else if let longest = deliveryLags.last {
                let n = deliveryLags.count
                let median = (deliveryLags[(n - 1) / 2] + deliveryLags[n / 2]) / 2
                Text(n == 1 ? "1 alert · \(elapsed(longest))" :
                        "\(n) alerts · Median \(elapsed(median)) · Longest \(elapsed(longest))")
            } else {
                help("No matching alerts in Notification Centre. Refresh after a new alert, before clearing it.")
            }
            help("This summary covers current alerts in Notification Centre. Timing runs from Inbox import to iOS delivery. It excludes snoozes, earlier delays in Shortcuts and the time until you see a banner.")
        }
    }

    private func elapsed(_ seconds: TimeInterval) -> String {
        seconds < 0.1 ? "under 0.1 s" : seconds.formatted(.number.precision(.fractionLength(0...1))) + " s"
    }

    private func stamp(_ value: Date) -> String {
        value.formatted(date: .abbreviated, time: .shortened)
    }

    private func sourceHealth(_ source: Source) -> some View {
        let receipt = receipts[source]
        return HStack(alignment: .top, spacing: 12) {
            Image(source.rawValue).resizable().scaledToFit().frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                layout {
                    Text(source.name).font(.custom("Nunito-ExtraBold", size: 17, relativeTo: .body))
                    Spacer()
                    if !countFailed {
                        Text("\(live[source, default: 0]) in inbox")
                            .font(.custom("Nunito-Bold", size: 14, relativeTo: .subheadline))
                            .foregroundStyle(.secondary)
                    }
                }
                if let receipt {
                    Text("Last import · " + stamp(receipt.date)).foregroundStyle(.secondary)
                    switch receipt.outcome {
                    case .imported: Label("Imported", systemImage: "tray.and.arrow.down")
                    case .requested: Label("Banner requested", systemImage: "bell.badge").foregroundStyle(accent)
                    case .held: Label("Held by mode or rule", systemImage: "bell.slash")
                    case .failed: Label("Imported · banner failed", systemImage: "exclamationmark.triangle")
                    }
                    if let failed = receipt.lastFailure, receipt.outcome != .failed {
                        Text("Previous failure · " + stamp(failed)).foregroundStyle(.secondary)
                    }
                } else if let date = latest[source], !countFailed {
                    Text(stamp(date)).foregroundStyle(.secondary)
                    Text("Before banner tracking").foregroundStyle(.secondary)
                } else {
                    Text("No import recorded").foregroundStyle(.secondary)
                }
                if let timing = deliveries[source] {
                    Label("Last measured · \(elapsed(timing.seconds)) · \(stamp(timing.date))", systemImage: "timer")
                } else {
                    Label("No delivery measured yet", systemImage: "timer").foregroundStyle(.secondary)
                }
                if let clear = clears[source] {
                    Label("Auto-clear · \(clear.count) newly read · \(stamp(clear.date))", systemImage: "checkmark.circle")
                        .foregroundStyle(accent)
                } else {
                    Label("No auto-clear recorded", systemImage: "clock").foregroundStyle(.secondary)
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
                    Text("Connect your iPhone and check renewal in A-Worthy Desktop. For manual renewal, use the same app ID and team in Xcode.")
                        .font(.custom("Nunito-ExtraBold", size: 16, relativeTo: .body))
                } else if reminderScheduled && allowed {
                    Text("Reminder scheduled for \(stamp(reminder))").foregroundStyle(.secondary)
                } else {
                    Text(allowed ? "Reminder unavailable. Refresh to try again." : "Allow notifications to get a reminder before expiry.")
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
            if !allowed { accessHint }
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
            Text("Only the listed apps are accepted. The action can run while locked after the first unlock. Ordinary previews expire after seven days. Saved and Needs reply previews stay on this phone until you clear their flags or dismiss them.")
            Text("Choose All alerts on the dashboard to let every app through. Other modes keep lower-priority previews in the inbox without a banner. These controls affect only A-Worthy alerts.")
            Divider()
            Text("VIP conversations").font(.custom("Nunito-Black", size: 21, relativeTo: .title3))
            Text("Star a conversation to let it through every mode unless you mute it directly. A VIP rule matches the app and title, even after previews expire.").foregroundStyle(.secondary)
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
        scheduledSummary = settings.scheduledDeliverySetting == .enabled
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
        await updateImports(delivered: shown.compactMap { notification in
            Banner.entryID(notification.request.identifier).map { ($0, notification.date) }
        })
    }

    @MainActor private func updateImports(delivered: [(UUID, Date)]? = nil) async {
        do {
            let rows = try await InboxStore.shared.load()
            guard !Task.isCancelled else { return }
            let shown: [(UUID, Date)]
            if let delivered { shown = delivered } else { shown = await Delivery.deliveredReceipts() }
            guard !Task.isCancelled else { return }
            deliveryLags = InboxHealth.observeDeliveries(entries: rows, delivered: shown)
            let groups = Dictionary(grouping: rows, by: \.source)
            live = groups.mapValues(\.count)
            latest = groups.compactMapValues { $0.first?.date }
            countFailed = false
        } catch {
            countFailed = true
        }
        clears = Dictionary(uniqueKeysWithValues: Source.allCases.compactMap { source in
            InboxHealth.lastClear(source).map { (source, $0) }
        })
        deliveries = Dictionary(uniqueKeysWithValues: Source.allCases.compactMap { source in
            InboxHealth.lastDelivery(source).map { (source, $0) }
        })
        receipts = Dictionary(uniqueKeysWithValues: Source.allCases.compactMap { source in
            InboxHealth.receipt(source).map { (source, $0) }
        })
    }
}
