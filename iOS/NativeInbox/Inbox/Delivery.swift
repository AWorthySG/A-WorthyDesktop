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

    static let livePrefix = "inbox.live."
    static func sampleID(_ source: Source) -> String { "inbox.test." + source.rawValue }

    init(_ e: InboxEntry, sample: Bool = false) {
        source = e.source
        id = sample ? Self.sampleID(e.source) : Self.livePrefix + e.id.uuidString
        group = "aw." + e.source.rawValue
        title = "A-Worthy · " + e.source.name
        let headings = [e.title, e.subtitle == e.title ? "" : e.subtitle].filter { !$0.isEmpty }
        subtitle = headings.joined(separator: " · ")
        body = e.body.isEmpty ? "New \(e.source.name) notification" : e.body
    }

    static func sample(_ source: Source) throws -> Banner {
        let packet = [source.bundleID, "Test alert", "", "Your \(source.name) preview is ready."].joined(separator: "|AW2|")
        return try Banner(InboxEntry.parse(packet), sample: true)
    }

    static func entryID(_ identifier: String) -> UUID? {
        guard identifier.hasPrefix(livePrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(livePrefix.count)))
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
    case disabled, permission, storage, scheduling
    var errorDescription: String? {
        switch self {
        case .disabled: "Open A-Worthy Inbox and enable Shortcuts in Alert setup."
        case .permission: "Preview saved. Enable notifications for A-Worthy Inbox in Settings."
        case .storage: "A-Worthy Inbox could not save the alert. Check device storage and unlock after restart."
        case .scheduling: "Preview saved. Check the notification settings for A-Worthy Inbox."
        }
    }
}

enum Delivery {
    static let captureKey = "shortcuts.enabled"
    static let sampleIDs = Source.allCases.map { Banner.sampleID($0) }

    static func receive(_ text: String, enabled: Bool, store: InboxStore,
                        post: (Banner) async throws -> Void) async throws {
        guard enabled else { throw DeliveryIssue.disabled }
        let entry = try InboxEntry.parse(text)
        do { try await store.insert(entry) } catch { throw DeliveryIssue.storage }
        NotificationCenter.default.post(name: .inboxReceived, object: nil)
        try await post(Banner(entry))
    }

    static func post(_ banner: Banner) async throws {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else {
            throw DeliveryIssue.permission
        }
        do { try await banner.schedule { try await center.add($0) } }
        catch { throw DeliveryIssue.scheduling }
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
        try await Delivery.receive(packet,
            enabled: UserDefaults.standard.bool(forKey: Delivery.captureKey),
            store: .shared, post: Delivery.post)
        return .result()
    }
}
