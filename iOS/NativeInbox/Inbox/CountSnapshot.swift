import Foundation
#if os(iOS)
import Security
import WidgetKit
#endif

// Only the app writes this record. No titles, text, contact IDs or file access
// are shared with the extension. One per-device item, never synced via iCloud.
struct CountSnapshot: Codable, Equatable, Sendable {
    static let kind = "AWorthyInboxLauncher"
    static let sources = ["whatsapp", "telegram", "messages", "mail", "chatgpt", "claude", "instagram", "facebook", "rednote"]
    let counts: [String: Int]
    let updated: Date
    var total: Int { counts.values.reduce(0, +) }

    init(_ values: [String: Int], now: Date = Date()) {
        counts = values.filter { Self.sources.contains($0.key) && $0.value > 0 }
        updated = now
    }

    #if os(iOS)
    private static var query: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "InboxCountAccessGroup") as? String,
              !group.contains("$"), !group.isEmpty else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "aw.inbox.unread",
                kSecAttrAccount as String: "totals.v1"]
    }

    static func read() -> Self? {
        guard var q = query else { return nil }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: bytes)
    }

    @discardableResult func publish() -> Bool {
        guard var q = Self.query, let data = try? JSONEncoder().encode(self) else { return false }
        let previous = Self.read()
        if previous?.counts == counts { return true }
        let changes = [kSecValueData as String: data]
        var status = SecItemUpdate(q as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q[kSecValueData as String] = data
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
        return true
    }
    #endif
}
