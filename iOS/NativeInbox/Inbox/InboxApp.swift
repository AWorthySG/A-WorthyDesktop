import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

#if os(iOS)
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        #if DEBUG
        if let mode = ProcessInfo.processInfo.environment["AW_INBOX_SAMPLE_CHECK"],
           mode == "run" || mode == "report" || mode == "clear" || Source(rawValue: mode) != nil {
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
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { done(); return }
        let key = response.notification.request.identifier
        Task { @MainActor in
            if let id = Banner.entryID(key) {
                InboxModel.shared.follow(id)
            } else if Delivery.sampleIDs.contains(key) {
                InboxModel.shared.showSetup = true
            }
            done()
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

    static func perform(mode: String) async {
        let center = UNUserNotificationCenter.current()
        if mode == "clear" { Delivery.clearSamples() }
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
            let output: [String: Any] = [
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
                _ = try await center.requestAuthorization(options: [.alert])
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
                .alert("A-Worthy Inbox", isPresented: Binding(
                    get: { model.problem != nil },
                    set: { if !$0 { model.problem = nil } }
                )) {
                    Button("OK") { model.problem = nil }
                } message: { Text(model.problem ?? "") }
                .onReceive(NotificationCenter.default.publisher(for: .inboxReceived).receive(on: RunLoop.main)) { _ in
                    if phase == .active { model.refresh() }
                }
                .task { model.refresh() }
                .onChange(of: phase) { _, state in
                    if state == .active { model.refresh() }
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
