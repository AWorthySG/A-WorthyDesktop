import SwiftUI
import Combine
import UserNotifications
#if os(iOS)
import UIKit
#endif

#if os(iOS)
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories([InboxAction.notificationCategory])
        #if DEBUG
        if let mode = ProcessInfo.processInfo.environment["AW_INBOX_SAMPLE_CHECK"],
           mode == "run" || mode == "verify" || mode == "report" || mode == "clear" || Source(rawValue: mode) != nil {
            Task { @MainActor in await SampleCheck.perform(mode: mode) }
        }
        #endif
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.list, .banner])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let key = response.notification.request.identifier
        let action = response.actionIdentifier
        Task { @MainActor in
            defer { done() }
            if let id = Banner.entryID(key) {
                if action == UNNotificationDefaultActionIdentifier {
                    await InboxModel.shared.follow(id)
                } else if action == UNNotificationDismissActionIdentifier {
                    // Acknowledge only the explicitly dismissed copy. Keep saved items and replies.
                    await InboxModel.shared.handle(.read, id: id)
                } else if let choice = InboxAction(rawValue: action) {
                    await InboxModel.shared.handle(choice, id: id)
                }
            } else if action == UNNotificationDefaultActionIdentifier, Digest.ids.contains(key) {
                let model = InboxModel.shared
                model.showSetup = false
                if key == Digest.replies {
                    model.showBriefing = false
                    model.replyFilterRequested = true
                } else {
                    model.briefingLesson = key == Digest.lesson
                    model.showBriefing = true
                }
            } else if action == UNNotificationDefaultActionIdentifier,
                      Delivery.sampleIDs.contains(key) || key == InboxHealth.renewalID {
                InboxModel.shared.showSetup = true
            }
        }
    }
}

#if DEBUG
/// Xcode-only smoke test. Only samples are opened for image comparison.
/// Real alerts contribute a count only. No message text or receipt IDs leave the phone.
@MainActor private enum SampleCheck {
    private static func sameImage(_ sample: Banner, _ request: UNNotificationRequest) -> Bool {
        guard sample.matches(request),
              let local = Banner.artworkDirectory?.appendingPathComponent(sample.source.rawValue + ".png"),
              let attachment = request.content.attachments.first else { return false }
        let url = attachment.url
        let acquired = url.startAccessingSecurityScopedResource()
        defer { if acquired { url.stopAccessingSecurityScopedResource() } }
        return FileManager.default.contentsEqual(atPath: local.path, andPath: url.path)
    }

    // Run only when explicitly requested by the developer. Verify a scheduled
    // reminder on the physical device without writing to the user's real inbox.
    private static func checkReminder() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let entry = InboxEntry(source: .telegram, title: "Snooze check", subtitle: "", body: "Sample")
        let hidden = (try? await InboxStore.shared.preferences().privacy) ?? true
        let banner = Banner(entry, privatePreview: hidden)
        defer { InboxAlerts.local.remove([entry.id], true) }
        do {
            try await InboxAlerts.local.schedule(entry, 900)
            let pending = await center.pendingNotificationRequests()
            guard let request = pending.first(where: { $0.identifier == banner.id }),
                  banner.matches(request), request.content.categoryIdentifier == InboxAction.category,
                  (request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 900 else { return false }
            let protected = Banner(entry, privatePreview: true)
            try await Delivery.post(protected, after: 900)
            let revised = await center.pendingNotificationRequests().filter { $0.identifier == banner.id }
            guard revised.count == 1, protected.matches(revised[0]), revised[0].content.subtitle.isEmpty,
                  !revised[0].content.body.contains("Sample") else { return false }
            InboxAlerts.local.remove([entry.id], true)
            let remaining = await center.pendingNotificationRequests()
            return !remaining.contains { $0.identifier == banner.id }
        } catch { return false }
    }

    static func perform(mode: String) async {
        let center = UNUserNotificationCenter.current()
        if mode == "clear" { Delivery.clearSamples() }
        await InboxHealth.renewIfNeeded()
        let snooze = mode == "verify" ? await checkReminder() : false
        func report(_ state: String) async -> [Source] {
            let settings = await center.notificationSettings()
            let pending = await center.pendingNotificationRequests()
            let shown = await center.deliveredNotifications()
            let delivered = Source.allCases.filter { source in
                guard let sample = try? Banner.sample(source) else { return false }
                return shown.contains { sample.matches($0.request) }
            }
            let queued = Source.allCases.filter { source in
                guard let sample = try? Banner.sample(source) else { return false }
                return pending.contains { sample.matches($0) }
            }
            let verified = delivered.filter { source in
                guard let sample = try? Banner.sample(source) else { return false }
                return shown.contains { sameImage(sample, $0.request) }
            }
            let live = shown.filter { notice in
                let request = notice.request
                guard Banner.entryID(request.identifier) != nil else { return false }
                return Source.allCases.contains {
                    request.content.threadIdentifier == "aw." + $0.rawValue && Banner.hasMascot($0, in: request)
                }
            }
            let missing = Source.allCases.filter { !delivered.contains($0) && !queued.contains($0) }
            let renewal = InboxHealth.expiry.map { date in
                pending.contains { InboxHealth.matches($0, expiry: date) }
            } ?? false
            let categories = await center.notificationCategories()
            let actions = categories.first { $0.identifier == InboxAction.category }?.actions.count ?? 0
            let prefs = try? await InboxStore.shared.preferences()
            let entries = (try? await InboxStore.shared.load()) ?? []
            let lags = InboxHealth.deliveryLags(entries: entries, delivered: shown.compactMap { notice in
                guard let id = Banner.entryID(notice.request.identifier) else { return nil }
                return (id, notice.date)
            })
            await Delivery.updateBadge()
            let totals = try? await InboxStore.shared.unreadBySource()
            let snapshot = CountSnapshot.read()
            let verifiedCounts = totals.map { counts in
                CountSnapshot(Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) })).counts == snapshot?.counts
            } ?? false
            let output: [String: Any] = [
                "scheduledDelivery": settings.scheduledDeliverySetting == .enabled,
                "alertStyle": settings.alertStyle.rawValue,
                "timedLiveAlerts": lags.count,
                "maxImportToDeliverySeconds": lags.last ?? -1,
                "delayedAtLeastOneMinute": lags.filter { $0 >= 60 }.count,
                "explicitDismissal": categories.contains {
                    $0.identifier == InboxAction.category && $0.options.contains(.customDismissAction)
                },
                "widgetCountsMatch": verifiedCounts,
                "realSources": Source.allCases.filter { InboxHealth.receipt($0) != nil }.count,
                "activeOrder": UserDefaults.standard.bool(forKey: "groupInboxByApp") ? "app" :
                    (UserDefaults.standard.object(forKey: "priorityInbox") as? Bool ?? true ? "priority" : "date"),
                "privacy": prefs?.privacy ?? false,
                "briefingsOptIn": prefs?.morningBrief == true || prefs?.eveningBrief == true,
                "timedLesson": prefs?.isTeaching() ?? false,
                "snoozeChecked": mode == "verify", "snoozePassed": snooze,
                "badges": settings.badgeSetting == .enabled, "quickActions": actions,
                "expiryFound": InboxHealth.expiry != nil, "renewalScheduled": renewal,
                "currentMode": prefs?.mode.rawValue ?? "unavailable",
                "time": Date().timeIntervalSince1970, "state": state,
                "authorized": settings.authorizationStatus == .authorized,
                "lockScreen": settings.lockScreenSetting == .enabled,
                "banners": settings.alertSetting == .enabled,
                "notificationCenter": settings.notificationCenterSetting == .enabled,
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                "shortcutsEnabled": UserDefaults.standard.bool(forKey: Delivery.captureKey),
                "exactSampleArt": verified.map(\.name), "liveWithArt": live.count,
                "retainedSamples": shown.filter { Delivery.sampleIDs.contains($0.request.identifier) }.count,
                "delivered": delivered.map(\.name), "pending": queued.map(\.name),
                "missing": missing.map(\.name)
            ]
            let url = URL.cachesDirectory.appending(path: "AW-SampleCheck.json")
            try? JSONSerialization.data(withJSONObject: output).write(to: url, options: .atomic)
            return missing
        }
        let missing = await report("initial")
        let requested = missing.filter { mode == "run" || $0.rawValue == mode }
        guard !requested.isEmpty else { return }
        do {
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = await report("asking")
                _ = try await center.requestAuthorization(options: [.alert, .badge])
            }
            guard await center.notificationSettings().authorizationStatus == .authorized else {
                _ = await report("permission required")
                return
            }
            try await Delivery.test(requested)
            _ = await report("scheduled")
            let polls = Int(Delivery.sampleDelay(requested.count - 1) / 4) + 1
            for _ in 0..<polls {
                try await Task.sleep(for: .seconds(4))
                _ = await report("checking")
            }
            _ = await report("finished")
        } catch {
            _ = await report("interrupted")
        }
    }
}
#endif
#endif

@main
struct InboxApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @StateObject private var model = InboxModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            InboxView(model: model)
                .sheet(isPresented: $model.showSetup) {
                    SetupView()
                }
                .sheet(isPresented: $model.showBriefing) {
                    BriefingView(model: model)
                }
                .alert("A-Worthy Inbox", isPresented: Binding(
                    get: { model.problem != nil },
                    set: { if !$0 { model.problem = nil } }
                )) {
                    Button("OK") { model.problem = nil }
                } message: { Text(model.problem ?? "") }
                .onReceive(NotificationCenter.default.publisher(for: .inboxReceived)
                    .throttle(for: .milliseconds(300), scheduler: RunLoop.main, latest: true)) { _ in
                    if phase == .active { model.refresh() }
                }
                .task(id: phase) {
                    guard phase == .active else { return }
                    await model.becameActive()
                    await InboxHealth.renewIfNeeded()
                    _ = await SummaryScheduler.shared.refresh()
                }
                .privacySensitive()
                .overlay {
                    if phase != .active {
                        ZStack {
                            Color(white: 0.96).ignoresSafeArea()
                            Image("bell").resizable().scaledToFit().frame(width: 90)
                        }.allowsHitTesting(false)
                    }
                }
        }
    }
}
