import Foundation
import UserNotifications

@main
struct DeliveryTests {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aw-samples-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = InboxStore(directory: root)
        var posted = [Banner]()
        let collect: (Banner) async throws -> Void = { posted.append($0) }
        let input = "ph.telegra.Telegraph|AW2|Test|AW2||AW2|Example"
        do {
            try await Delivery.receive(input, enabled: false, store: store, post: collect)
            fatalError("Unexpected delivery before opt-in")
        } catch DeliveryIssue.disabled {}
        do {
            try await Delivery.receive("com.apple.mobilecal|AW2|A|AW2|B|AW2|C", enabled: true, store: store, post: collect)
            fatalError("Unexpected Calendar delivery")
        } catch InboxEntry.PacketError.unknownSource {}
        let initial = try await store.load()
        precondition(posted.isEmpty && initial.isEmpty)
        let count = Source.allCases.count
        precondition(Set(Delivery.sampleIDs).count == count)
        for (index, source) in Source.allCases.enumerated() {
            let sample = try Banner.sample(source)
            let r = sample.request(after: Delivery.sampleDelay(index))
            checkArtwork(r, source: source)
            precondition(r.identifier == Banner.sampleID(source))
            precondition(Banner.entryID(r.identifier) == nil)
            precondition(sample.matches(r) && r.content.title == "A-Worthy · " + source.name)
            precondition(r.content.body.contains(source.name) && r.content.subtitle == "Test alert")
            precondition(r.content.badge == nil && r.content.sound == nil && r.content.userInfo.isEmpty)
            precondition((r.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == TimeInterval(8 + 5 * index))
        }
        let afterTests = try await store.load()
        precondition(afterTests.isEmpty)
        print("PASS  \(count) silent sample requests, zero stored samples, opt-in and allowlist")
        try await checkFallback()
        for source in Source.allCases {
            let payload = source.bundleID + "|AW2|Example|AW2|Example|AW2|Hello 🙂"
            try await Delivery.receive(payload, enabled: true, store: store, post: collect)
        }
        let live = try await store.load()
        precondition(live.count == count && posted.count == count && Set(posted.map(\.group)).count == count)
        for e in live {
            let expected = Banner(e)
            let banner = posted.first { $0.id == expected.id }!
            let r = banner.request()
            checkArtwork(r, source: e.source)
            precondition(Banner.entryID(r.identifier) == e.id)
            precondition(r.content.title == "A-Worthy · " + e.source.name)
            precondition(r.content.subtitle == "Example" && r.content.body == "Hello 🙂")
            precondition(r.content.sound == nil && r.trigger == nil && expected.matches(r))
            precondition(!Delivery.sampleIDs.contains(r.identifier))
            precondition(!r.identifier.contains("Example"))
        }
        precondition(Banner(tryEmpty()).body == "New Mail notification")
        print("PASS  \(count) notification requests, content, IDs, grouping, empty fallback and tap routing")
        do {
            try await Delivery.receive(input, enabled: true, store: store) { _ in throw DeliveryIssue.permission }
            fatalError("Permission failure was not surfaced")
        } catch DeliveryIssue.permission {}
        let withDenied = try await store.load()
        precondition(withDenied.count == count + 1)
        print("PASS  Permission failure still preserves the incoming preview locally")
    }

    private static func checkArtwork(_ request: UNNotificationRequest, source: Source) {
        let images = request.content.attachments
        precondition(images.count == 1, "Expected one mascot for \(source.name)")
        precondition(images[0].identifier == "aw.mascot." + source.rawValue)
        precondition(images[0].type == "public.png")
        precondition(images[0].url.lastPathComponent == source.rawValue + ".png")
    }

    private static func checkFallback() async throws {
        let sample = try Banner.sample(.telegram)
        let plain = sample.request(artworkDirectory: nil)
        precondition(plain.content.attachments.isEmpty && !sample.matches(plain))
        let content = plain.content.mutableCopy() as! UNMutableNotificationContent
        content.attachments = try Banner.sample(.whatsapp).request().content.attachments
        let wrong = UNNotificationRequest(identifier: plain.identifier, content: content, trigger: nil)
        precondition(!sample.matches(wrong), "Another app's mascot must not pass the delivery check")

        var attempts = [UNNotificationRequest]()
        try await sample.schedule(after: 8) { request in
            attempts.append(request)
            if attempts.count == 1 { throw NSError(domain: UNErrorDomain, code: 105) }
        }
        precondition(attempts.count == 2 && sample.matches(attempts[0]))
        let retry = attempts[1]
        precondition(retry.identifier == plain.identifier && retry.content.attachments.isEmpty)
        precondition(retry.content.title == plain.content.title && retry.content.subtitle == plain.content.subtitle)
        precondition(retry.content.body == plain.content.body && retry.content.threadIdentifier == plain.content.threadIdentifier)
        precondition(retry.content.sound == nil && retry.content.badge == nil && retry.content.userInfo.isEmpty)
        precondition((retry.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 8)
        for failure in [NSError(domain: UNErrorDomain, code: 1), NSError(domain: NSCocoaErrorDomain, code: 105)] {
            attempts.removeAll()
            do {
                try await sample.schedule { request in
                    attempts.append(request)
                    throw failure
                }
                fatalError("A non-attachment failure must propagate")
            } catch {
                precondition(attempts.count == 1 && sample.matches(attempts[0]))
            }
        }
        print("PASS  Mascot identity, plain fallback on attachment failure and no unrelated retries")
    }

    private static func tryEmpty() -> InboxEntry {
        InboxEntry(source: .mail, title: "", subtitle: "", body: "")
    }
}
