import AppIntents
import Foundation
import UserNotifications

/// Only an opaque receipt ID travels back into the app when someone taps a banner.
struct Banner: Sendable, Equatable {
    let source: Source
    let id: String
    let group: String
    let title: String
    let subtitle: String
    let body: String

    // Keep the old identifier for snoozes so a new snooze still replaces one
    // scheduled by an earlier build. A late live post can never overwrite it.
    static let reminderPrefix = "inbox.live."
    static let livePrefix = "inbox.now."
    static func sampleID(_ source: Source) -> String { "inbox.test." + source.rawValue }

    init(_ e: InboxEntry, sample: Bool = false, privatePreview: Bool = false, reminder: Bool = false) {
        source = e.source
        id = sample ? Self.sampleID(e.source) : (reminder ? Self.reminderPrefix : Self.livePrefix) + e.id.uuidString
        group = "aw." + e.source.rawValue
        title = "A-Worthy · " + e.source.name
        let headings = [e.title, e.subtitle == e.title ? "" : e.subtitle].filter { !$0.isEmpty }
        subtitle = privatePreview ? "" : headings.joined(separator: " · ")
        body = privatePreview || e.body.isEmpty ? "New \(e.source.name) notification" : e.body
    }

    static func sample(_ source: Source) throws -> Banner {
        let packet = [source.bundleID, "Test alert", "", "Your \(source.name) preview is ready."].joined(separator: "|AW2|")
        return try Banner(InboxEntry.parse(packet), sample: true)
    }

    static func entryID(_ identifier: String) -> UUID? {
        let prefix = identifier.hasPrefix(livePrefix) ? livePrefix : reminderPrefix
        guard identifier.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(prefix.count)))
    }

    // iOS copies attachments from the bundle. This keeps the artwork available
    // while locked and avoids writing a temporary file for every incoming alert.
    static let artworkDirectory = Bundle.main.resourceURL?.appendingPathComponent("NotificationArt", isDirectory: true)

    static func hasMascot(_ source: Source, in request: UNNotificationRequest) -> Bool {
        let images = request.content.attachments
        return images.count == 1 && images[0].identifier == "aw.mascot." + source.rawValue &&
            images[0].type == "public.png"
    }

    func request(after delay: TimeInterval? = nil, artworkDirectory: URL? = Banner.artworkDirectory) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        if Self.entryID(id) != nil { content.categoryIdentifier = InboxAction.category }
        content.threadIdentifier = group
        content.title = title
        content.subtitle = subtitle
        content.body = body
        // The original app supplies sound. Do not double-ring or replace its badge.
        content.sound = nil
        if let png = artworkDirectory?.appendingPathComponent(source.rawValue + ".png"),
           FileManager.default.isReadableFile(atPath: png.path),
           let image = try? UNNotificationAttachment(identifier: "aw.mascot." + source.rawValue, url: png,
               options: [UNNotificationAttachmentOptionsThumbnailHiddenKey: false]) {
            content.attachments = [image]
        }
        let trigger = delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    func schedule(after delay: TimeInterval? = nil, submit: (UNNotificationRequest) async throws -> Void) async throws {
        let alert = request(after: delay)
        do {
            try await submit(alert)
        } catch {
            // Retry only an attachment failure, retaining the notification ID and timing.
            let failure = error as NSError
            guard !alert.content.attachments.isEmpty, failure.domain == UNErrorDomain,
                  (UNError.attachmentInvalidURL.rawValue...UNError.attachmentCorrupt.rawValue).contains(failure.code)
            else { throw error }
            try await submit(request(after: delay, artworkDirectory: nil))
        }
    }

    func matches(_ request: UNNotificationRequest) -> Bool {
        let c = request.content
        return id == request.identifier && group == c.threadIdentifier && title == c.title &&
            subtitle == c.subtitle && body == c.body && Self.hasMascot(source, in: request)
    }
}

extension Notification.Name {
    static let inboxReceived = Notification.Name("AWInboxReceived")
}

enum DeliveryIssue: LocalizedError {
    case disabled, permission, storage, scheduling, reminder
    var errorDescription: String? {
        switch self {
        case .disabled: "Open A-Worthy Inbox and enable Shortcuts in Alert setup."
        case .permission: "Preview saved. Enable notifications for A-Worthy Inbox in Settings."
        case .storage: "A-Worthy Inbox could not save the alert. Check device storage and unlock after restart."
        case .reminder: "Saved, but the reminder could not be scheduled. Check notification access."
        case .scheduling: "Preview saved. Check the notification settings for A-Worthy Inbox."
        }
    }
}

enum InboxAction: String, CaseIterable {
    case read = "aw.read"
    case save = "aw.save"
    case later = "aw.later"

    static let category = "aw.receipt"
    static var notificationCategory: UNNotificationCategory {
        let actions = zip(allCases, ["Mark read", "Save", "In 15 minutes"]).map {
            UNNotificationAction(identifier: $0.0.rawValue, title: $0.1, options: [.authenticationRequired])
        }
        return UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [],
                                      options: [.customDismissAction])
    }
}

enum Delivery {
    static let captureKey = "shortcuts.enabled"
    static let sampleIDs = Source.allCases.map { Banner.sampleID($0) }

    // Samples never use this path. Only accepted Shortcuts packets affect live health.
    static func receive(_ text: String, enabled: Bool, store: InboxStore,
                        record: (Source, Date, InboxHealth.Outcome) -> Void = { _, _, _ in },
                        retract: (String) -> Void = withdrawLive,
                        post: (Banner) async throws -> Void) async throws {
        guard enabled else { throw DeliveryIssue.disabled }
        let entry = try InboxEntry.parse(text)
        let prefs: InboxPreferences
        do {
            guard let accepted = try await store.accept(entry) else { return }
            prefs = accepted
        } catch { throw DeliveryIssue.storage }
        record(entry.source, entry.date, .imported)
        // Submit the live alert before the dashboard starts reloading the inbox.
        // Held previews and failed requests still need to refresh the feed.
        defer { NotificationCenter.default.post(name: .inboxReceived, object: nil) }
        guard prefs.allows(entry) else {
            record(entry.source, entry.date, .held)
            return
        }
        do {
            let banner = Banner(entry, privatePreview: prefs.privacy)
            try await post(banner)
            // A Shortcuts clear, dismissal or snooze can finish while add() is
            // suspended. Reconcile just this live request, never the whole app.
            if (try? await store.shouldPresentLive(entry)) == false { retract(banner.id) }
            record(entry.source, entry.date, .requested)
        } catch {
            record(entry.source, entry.date, .failed)
            throw error
        }
    }

    private static func withdrawLive(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    static func deliveredReceipts() async -> [(UUID, Date)] {
        let shown = await UNUserNotificationCenter.current().deliveredNotifications()
        return shown.compactMap { note in
            Banner.entryID(note.request.identifier).map { ($0, note.date) }
        }
    }

    static func acknowledge(_ source: Source, through cutoff: Date, store: InboxStore,
                            defaults: UserDefaults = .standard,
                            delivered: () async -> [(UUID, Date)] = deliveredReceipts,
                            remove: (Set<UUID>) -> Void) async throws {
        // Snapshot delivery times before removing the alerts. The cutoff pre-dates
        // that await so arrivals during the lookup remain unread.
        let shown = await delivered()
        let rows = try await store.acknowledge(source, through: cutoff)
        remove(Set(rows.map(\.id)))
        InboxHealth.observeDeliveries(entries: rows, delivered: shown, defaults: defaults)
        InboxHealth.recordClear(source, at: cutoff, count: rows.lazy.filter { !$0.read }.count, defaults: defaults)
    }

    static func post(_ banner: Banner, after delay: TimeInterval? = nil) async throws {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else {
            throw DeliveryIssue.permission
        }
        do { try await banner.schedule(after: delay) { try await center.add($0) } }
        catch { throw DeliveryIssue.scheduling }
    }

    static func updateBadge() async {
        #if os(iOS)
        await BadgeWriter.shared.update()
        #endif
    }

    static func protectSnoozes() async throws {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        let reminders = await center.pendingNotificationRequests().filter {
            $0.identifier.hasPrefix(Banner.reminderPrefix) && Banner.entryID($0.identifier) != nil
        }
        // Remove unprotected copies first. A failed reschedule must not leave
        // a pending alert containing the original private text.
        center.removePendingNotificationRequests(withIdentifiers: reminders.map(\.identifier))
        var failed = false
        for reminder in reminders {
            guard let id = Banner.entryID(reminder.identifier),
                  let entry = try? await InboxStore.shared.entry(id),
                  let date = entry.snoozedUntil, date > Date() else { continue }
            do {
                try await post(Banner(entry, privatePreview: true, reminder: true), after: max(1, date.timeIntervalSinceNow))
            } catch {
                failed = true
                try? await InboxStore.shared.setSnooze(id, until: nil)
            }
        }
        if failed { throw DeliveryIssue.scheduling }
        #endif
    }

    static func importPreview(_ packet: String) async throws {
        do {
            try await receive(packet, enabled: UserDefaults.standard.bool(forKey: captureKey),
                              store: .shared, record: InboxHealth.record) { banner in
                try await post(banner)
            }
        } catch {
            // A banner can fail after the preview has already been safely imported.
            if let issue = error as? DeliveryIssue, issue == .permission || issue == .scheduling {
                await refreshAfterImport()
            }
            throw error
        }
        await refreshAfterImport()
    }

    private static func refreshAfterImport() async {
        await updateBadge()
        if (try? await InboxStore.shared.preferences().isTeaching()) == true {
            _ = await SummaryScheduler.shared.refresh()
        }
    }

    static func clearSamples() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: sampleIDs)
        center.removeDeliveredNotifications(withIdentifiers: sampleIDs)
    }

    static func sampleDelay(_ index: Int) -> TimeInterval {
        8 + 5 * Double(index)
    }

    static func test(_ sources: [Source]) async throws {
        let center = UNUserNotificationCenter.current()
        for (offset, source) in sources.enumerated() {
            let banner = try Banner.sample(source)
            center.removeDeliveredNotifications(withIdentifiers: [banner.id])
            try await banner.schedule(after: sampleDelay(offset)) { try await center.add($0) }
        }
    }
}

/// A local, write-only action for the existing A-Worthy Previews automation.
/// No return value carries inbox information to Siri, Shortcuts or another app.
struct CapturePreviewIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to A-Worthy Inbox"
    static let description = IntentDescription("Save an A-Worthy Previews notification on this iPhone and show a silent alert.")
    static var openAppWhenRun: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Notification text", description: "Bundle identifier, title, subtitle and body separated by |AW2|.")
    var packet: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$packet) to A-Worthy Inbox")
    }

    func perform() async throws -> some IntentResult {
        try await Delivery.importPreview(packet)
        return .result()
    }
}

#if os(iOS)
extension Source: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Inbox app" }
    static var caseDisplayRepresentations: [Source: DisplayRepresentation] {
        [.whatsapp: "WhatsApp", .telegram: "Telegram", .messages: "Messages", .mail: "Mail",
         .facebook: "Facebook", .instagram: "Instagram", .chatgpt: "ChatGPT", .claude: "Claude",
         .rednote: "Rednote"]
    }
}

/// Optional action for a user-selected app. The forwarding automation carries no read receipts.
struct AcknowledgePreviewsIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark A-Worthy previews read"
    static let description = IntentDescription("Clear this app’s current A-Worthy alerts and update the badge. Saved previews and future snoozes stay in Inbox.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "App") var source: Source

    static var parameterSummary: some ParameterSummary {
        Summary("Mark \(\.$source) previews read in A-Worthy Inbox")
    }

    func perform() async throws -> some IntentResult {
        try await Delivery.acknowledge(source, through: Date(), store: .shared) { ids in
            InboxAlerts.local.remove(ids, false)
        }
        NotificationCenter.default.post(name: .inboxReceived, object: nil)
        await Delivery.updateBadge()
        return .result()
    }
}

private actor BadgeWriter {
    static let shared = BadgeWriter()
    private var revision = 0

    func update() async {
        revision += 1
        let current = revision
        let center = UNUserNotificationCenter.current()
        let enabled = await center.notificationSettings().badgeSetting == .enabled
        guard let counts = try? await InboxStore.shared.unreadBySource(), revision == current else { return }
        let snapshot = CountSnapshot(Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) }))
        snapshot.publish()
        if enabled { try? await center.setBadgeCount(snapshot.total) }
    }
}
#endif
