import CryptoKit
import Foundation

enum Source: String, Codable, CaseIterable, Sendable {
    case whatsapp, telegram, messages, mail, facebook, instagram, chatgpt, claude, rednote

    var name: String {
        switch self {
        case .whatsapp: "WhatsApp"
        case .telegram: "Telegram"
        case .messages: "Messages"
        case .mail: "Mail"
        case .facebook: "Facebook"
        case .instagram: "Instagram"
        case .chatgpt: "ChatGPT"
        case .claude: "Claude"
        case .rednote: "Rednote"
        }
    }

    var bundleID: String {
        switch self {
        case .whatsapp: "net.whatsapp.WhatsApp"
        case .telegram: "ph.telegra.Telegraph"
        case .messages: "com.apple.MobileSMS"
        case .mail: "com.apple.mobilemail"
        case .facebook: "com.facebook.Facebook"
        case .instagram: "com.burbn.instagram"
        case .chatgpt: "com.openai.chat"
        case .claude: "com.anthropic.claude"
        case .rednote: "com.xingin.discover"
        }
    }

    // Never include user-supplied text in a launch URL.
    var openURL: URL {
        switch self {
        case .facebook: URL(string: "https://www.facebook.com/")!
        case .instagram: URL(string: "https://www.instagram.com/")!
        case .rednote: URL(string: "xhsdiscover://home")!
        default: URL(string: "shortcuts://run-shortcut?name=AW%20" + name)!
        }
    }
}

enum InboxMode: String, CaseIterable, Codable, Sendable {
    case all, teaching, development, administration, personal

    var label: String {
        switch self {
        case .all: "All alerts"
        case .teaching: "Teaching"
        case .development: "Development"
        case .administration: "Administration"
        case .personal: "Personal"
        }
    }

    // Modes decide which alerts can interrupt. Every receipt still enters the inbox.
    func allows(_ source: Source) -> Bool {
        switch self {
        case .all: true
        case .teaching: [.whatsapp, .messages, .telegram, .mail].contains(source)
        case .development: [.chatgpt, .claude, .telegram].contains(source)
        case .administration: [.mail, .messages, .whatsapp].contains(source)
        case .personal: [.whatsapp, .telegram, .messages, .facebook, .instagram, .rednote].contains(source)
        }
    }
}

enum InboxCategory: String, Codable, CaseIterable, Sendable {
    case family, teaching, administration, development, social, promotions, other

    var label: String { rawValue.capitalized }

    // Bounded preview text only. Never infer relationships from names, contacts or message content.
    private static let keywords: [(InboxCategory, Set<String>)] = [
        (.promotions, ["promo", "promos", "promotion", "promotions", "discount", "discounts", "sale",
                       "voucher", "vouchers", "coupon", "coupons", "cashback", "giveaway", "unsubscribe"]),
        (.administration, ["invoice", "payment", "receipt", "paynow", "transfer", "billing", "renewal",
                           "appointment", "booking", "transaction", "refund", "gst", "otp"]),
        (.teaching, ["lesson", "lessons", "class", "classes", "homework", "assignment", "student",
                     "students", "tuition", "tutor", "tutorial", "worksheet", "exam", "revision", "lms",
                     "economics", "econs", "whiteboard", "timetable", "marking"]),
        (.development, ["github", "codex", "xcode", "repository", "commit", "deployment", "deploy",
                        "debug", "build", "compiler", "swiftui", "branch", "vercel"])
    ]

    fileprivate static func infer(_ entry: InboxEntry) -> InboxCategory {
        let text = (entry.title + " " + entry.subtitle + " " + entry.body).lowercased()
        let words = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        for (category, terms) in keywords where !terms.isDisjoint(with: words) {
            return category
        }
        if text.contains("优惠券") || text.contains("限时折扣") || text.contains("% off") { return .promotions }
        if text.contains("缴费") || text.contains("发票") || text.contains("收款") { return .administration }
        if text.contains("补习") || text.contains("作业") || text.contains("上课") { return .teaching }
        if text.contains("pull request") || text.contains("代码") { return .development }
        switch entry.source {
        case .chatgpt, .claude: return .development
        case .instagram, .facebook, .rednote: return .social
        case .whatsapp, .messages, .telegram, .mail: return .other
        }
    }
}

struct InboxPreferences: Codable, Sendable, Equatable {
    var mode: InboxMode = .all
    var vipKeys: Set<String> = []
    var categoryRules: [String: InboxCategory] = [:]
    var mutes: [String: Date] = [:]
    var promotionsMutedUntil: Date?
    var privacy = false
    var teachingStarted: Date?
    var teachingUntil: Date?
    var morningBrief = false
    var eveningBrief = false

    static func vipLabel(_ key: String) -> String {
        let fields = key.split(separator: ":", maxSplits: 2)
        guard fields.count == 3, fields[1] == "title",
              let app = Source(rawValue: String(fields[0])) else { return "Unknown VIP" }
        return app.name + " · " + fields[2].capitalized
    }

    func isVIP(_ entry: InboxEntry) -> Bool {
        entry.canVIP && vipKeys.contains(entry.conversationKey)
    }

    func category(for entry: InboxEntry) -> InboxCategory {
        categoryRules[entry.conversationKey] ?? InboxCategory.infer(entry)
    }

    func priority(for entry: InboxEntry) -> Int {
        if isVIP(entry) { return 7 }
        switch category(for: entry) {
        case .family: return 6
        case .teaching: return 5
        case .administration: return 4
        case .development: return 3
        case .social: return 2
        case .other: return 1
        case .promotions: return 0
        }
    }

    func isTeaching(at time: Date = Date()) -> Bool {
        guard let teachingUntil, time < teachingUntil else { return false }
        return teachingStarted.map { $0 <= time } ?? true
    }

    // A timed session preserves the previous mode. No background timer is required.
    func effectiveMode(at time: Date = Date()) -> InboxMode {
        isTeaching(at: time) ? .teaching : mode
    }

    func isMuted(_ entry: InboxEntry, at time: Date = Date()) -> Bool {
        if let until = mutes[entry.conversationKey], until > time { return true }
        guard let until = promotionsMutedUntil, until > time, !isVIP(entry) else { return false }
        return category(for: entry) == .promotions
    }

    func allows(_ entry: InboxEntry, at time: Date = Date()) -> Bool {
        guard !isMuted(entry, at: time) else { return false }
        if isVIP(entry) { return true }
        return !isTeaching(at: time) && mode.allows(entry.source)
    }
}

// Missing fields are expected on devices upgrading in place. Keep the memberwise
// initializer and synthesized encoder while decoding old preferences conservatively.
extension InboxPreferences {
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mode = try values.decodeIfPresent(InboxMode.self, forKey: .mode) ?? .all
        vipKeys = try values.decodeIfPresent(Set<String>.self, forKey: .vipKeys) ?? []
        categoryRules = try values.decodeIfPresent([String: InboxCategory].self, forKey: .categoryRules) ?? [:]
        mutes = try values.decodeIfPresent([String: Date].self, forKey: .mutes) ?? [:]
        promotionsMutedUntil = try values.decodeIfPresent(Date.self, forKey: .promotionsMutedUntil)
        privacy = try values.decodeIfPresent(Bool.self, forKey: .privacy) ?? false
        teachingStarted = try values.decodeIfPresent(Date.self, forKey: .teachingStarted)
        teachingUntil = try values.decodeIfPresent(Date.self, forKey: .teachingUntil)
        morningBrief = try values.decodeIfPresent(Bool.self, forKey: .morningBrief) ?? false
        eveningBrief = try values.decodeIfPresent(Bool.self, forKey: .eveningBrief) ?? false
    }
}

struct InboxEntry: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let source: Source
    let title: String
    let subtitle: String
    let body: String
    let date: Date
    var read: Bool
    var saved: Bool
    var needsReply: Bool = false
    var snoozedUntil: Date? = nil
    private var packetDigest: Data?

    func isSnoozed(at time: Date = Date()) -> Bool {
        guard let snoozedUntil else { return false }
        return snoozedUntil > time
    }

    // Shortcuts provides no contact ID. A title is local to one source and an
    // untitled alert must never grant VIP status to another anonymous alert.
    var canVIP: Bool { !title.isEmpty }
    var conversationKey: String {
        let key = canVIP ? "title:" + title.lowercased() : "id:" + id.uuidString
        return source.rawValue + ":" + key
    }

    fileprivate var fingerprint: Data {
        packetDigest ?? Self.digest([source.rawValue, title, subtitle, body])
    }

    private static func digest(_ fields: [String]) -> Data {
        // Prefix each field with its byte length to avoid delimiter collisions.
        var hash = SHA256()
        for field in fields {
            hash.update(data: Data("\(field.utf8.count):".utf8))
            hash.update(data: Data(field.utf8))
        }
        return Data(hash.finalize())
    }

    init(id: UUID = UUID(), source: Source, title: String, subtitle: String, body: String,
         date: Date = Date(), read: Bool = false, saved: Bool = false, snoozedUntil: Date? = nil,
         needsReply: Bool = false) {
        self.id = id
        self.source = source
        self.title = Self.clean(title, limit: 96)
        self.subtitle = Self.clean(subtitle, limit: 120)
        self.body = Self.clean(body, limit: 240)
        self.date = date
        self.read = read
        self.saved = saved
        self.needsReply = needsReply
        self.snoozedUntil = snoozedUntil
        // Two distinct alerts can share the same clipped preview.
        if title != self.title || subtitle != self.subtitle || body != self.body {
            self.packetDigest = Self.digest([source.rawValue, title, subtitle, body])
        }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        source = try values.decode(Source.self, forKey: .source)
        title = try values.decode(String.self, forKey: .title)
        subtitle = try values.decode(String.self, forKey: .subtitle)
        body = try values.decode(String.self, forKey: .body)
        date = try values.decode(Date.self, forKey: .date)
        read = try values.decode(Bool.self, forKey: .read)
        saved = try values.decode(Bool.self, forKey: .saved)
        snoozedUntil = try values.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        packetDigest = try values.decodeIfPresent(Data.self, forKey: .packetDigest)
        needsReply = try values.decodeIfPresent(Bool.self, forKey: .needsReply) ?? false
    }

    enum PacketError: LocalizedError {
        case invalidFormat, unknownSource

        var errorDescription: String? {
            switch self {
            case .invalidFormat: "Check the four notification fields in Shortcuts."
            case .unknownSource: "Check the source app’s bundle identifier in Shortcuts."
            }
        }
    }

    static func parse(_ packet: String) throws -> InboxEntry {
        // Keep empty fields and any further literal separators in the body.
        let parts = packet.split(separator: "|AW2|", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4 else { throw PacketError.invalidFormat }
        let boundaries = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "\u{200B}\u{200E}\u{200F}\u{FEFF}"))
            .union(CharacterSet(charactersIn: "\u{202A}"..."\u{202E}"))
            .union(CharacterSet(charactersIn: "\u{2066}"..."\u{2069}"))
        let identifier = parts[0].trimmingCharacters(in: boundaries)
        guard identifier.utf8.count <= 64, identifier.utf8.allSatisfy({ $0 < 128 }),
              let source = Source.allCases.first(where: { $0.bundleID.lowercased() == identifier.lowercased() })
        else { throw PacketError.unknownSource }
        return InboxEntry(source: source, title: String(parts[1]), subtitle: String(parts[2]), body: String(parts[3]))
    }

    // Match the previous inbox's Unicode scalar limits, including the ellipsis.
    private static func clean(_ value: String, limit: Int) -> String {
        var output = String.UnicodeScalarView()
        var space = false
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0...31, 127...159, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF:
                space = true
            default:
                if scalar.properties.isWhitespace {
                    space = true
                    continue
                }
                if space && !output.isEmpty { output.append(" ") }
                space = false
                output.append(scalar)
                if output.count > limit { return String(output.prefix(limit - 1)) + "…" }
            }
        }
        return String(output)
    }
}

// Both the Shortcuts action and the UI use the same actor in the app process.
// Each receipt is independent, so an arrival never rewrites the whole inbox.
actor InboxStore {
    static let shared = InboxStore(directory: URL.applicationSupportDirectory
        .appending(path: "AWInbox-v1", directoryHint: .isDirectory))
    private static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    private static let duplicateWindow: TimeInterval = 8
    private var recent: [Data: Date] = [:]
    private var lastSweep: Date?

    // Populated by a normal UI load or the first badge request. Subsequent
    // background arrivals update counts without decoding every preview.
    private struct Receipt {
        let url: URL
        let expiry: Date
        let unread: Bool
        let source: Source
        let date: Date
        let needsReply: Bool

        init(_ entry: InboxEntry, at url: URL) {
            self.url = url
            expiry = InboxStore.expiry(of: entry)
            unread = !entry.read
            source = entry.source
            date = entry.date
            needsReply = entry.needsReply
        }
    }
    private var index: [UUID: Receipt]?
    private let directory: URL
    private let now: @Sendable () -> Date

    init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    private func prepareDirectory() throws {
        var folder = directory
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
    }

    // Keep the v1 name and schema. Older saved entries need no migration.
    // A snooze near the expiry boundary gets one day to be opened after it fires.
    private static func expiry(of entry: InboxEntry) -> Date {
        if entry.saved || entry.needsReply { return .distantFuture }
        return max(entry.date.addingTimeInterval(lifetime),
                   entry.snoozedUntil?.addingTimeInterval(86_400) ?? .distantPast)
    }

    private func files() throws -> [UUID: URL] {
        try prepareDirectory()
        let fm = FileManager.default
        let time = now()
        let cutoff = time.addingTimeInterval(-Self.lifetime)
        var paths = [UUID: URL]()
        for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.pathExtension == "json" {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 2, let stamp = Double(parts[0]), stamp.isFinite,
                  let id = UUID(uuidString: String(parts[1])) else { continue }
            let date = Date(timeIntervalSinceReferenceDate: stamp)
            if date <= cutoff {
                guard let e = try read(file, id: id), Self.expiry(of: e) > time else {
                    try fm.removeItem(at: file)
                    index?[id] = nil
                    continue
                }
            }
            // A cold Shortcuts invocation can follow a previous process by
            // milliseconds. Only rehydrate fingerprints in the retry window.
            if lastSweep == nil, abs(date.timeIntervalSince(time)) < Self.duplicateWindow,
               let entry = try read(file, id: id) {
                remember(entry)
            }
            paths[id] = file
        }
        lastSweep = time
        return paths
    }

    private func read(_ url: URL, id: UUID) throws -> InboxEntry? {
        let data = try Data(contentsOf: url)
        guard let entry = try? JSONDecoder().decode(InboxEntry.self, from: data),
              entry.id == id else { return nil }
        return entry
    }

    private func write<T: Encodable>(_ entry: T, to url: URL) throws {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        // Shortcuts can receive events while the iPhone is locked.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(entry).write(to: url, options: options)
    }

    private var preferenceURL: URL { directory.appending(path: "preferences.json") }

    func preferences() throws -> InboxPreferences {
        try prepareDirectory()
        guard FileManager.default.fileExists(atPath: preferenceURL.path) else { return InboxPreferences() }
        return try JSONDecoder().decode(InboxPreferences.self, from: Data(contentsOf: preferenceURL))
    }

    func editPreferences(_ edit: @Sendable (inout InboxPreferences) -> Void) throws {
        var prefs = try preferences()
        edit(&prefs)
        try write(prefs, to: preferenceURL)
    }

    func setMode(_ mode: InboxMode) throws {
        let time = now()
        try editPreferences { prefs in
            prefs.mode = mode
            // Preserve the elapsed interval for the after-class recap.
            if prefs.isTeaching(at: time) {
                prefs.teachingUntil = time
            } else if let start = prefs.teachingStarted, start > time {
                prefs.teachingStarted = nil
                prefs.teachingUntil = nil
            }
        }
    }

    func toggleVIP(_ entry: InboxEntry) throws {
        guard entry.canVIP else { return }
        try editPreferences { prefs in
            if !prefs.vipKeys.insert(entry.conversationKey).inserted {
                prefs.vipKeys.remove(entry.conversationKey)
            }
        }
    }

    func removeVIP(_ key: String) throws {
        try editPreferences { $0.vipKeys.remove(key) }
    }

    func load() throws -> [InboxEntry] {
        var receipts = [UUID: Receipt]()
        let entries = try files().compactMap { id, path -> InboxEntry? in
            guard let entry = try read(path, id: id), Self.expiry(of: entry) > now() else { return nil }
            receipts[id] = Receipt(entry, at: path)
            return entry
        }
        index = receipts
        return entries.sorted {
            $0.date == $1.date ? $0.id.uuidString > $1.id.uuidString : $0.date > $1.date
        }
    }

    func unreadCount() throws -> Int {
        if index == nil { _ = try load() }
        let time = now()
        return index?.values.lazy.filter { $0.unread && $0.expiry > time }.count ?? 0
    }

    func unreadBySource() throws -> [Source: Int] {
        if index == nil { _ = try load() }
        guard let index else { return [:] }
        let time = now()
        var counts = [Source: Int]()
        for receipt in index.values where receipt.unread && receipt.expiry > time {
            counts[receipt.source, default: 0] += 1
        }
        return counts
    }

    func sessionCount(from start: Date, through end: Date) throws -> Int {
        guard start <= end else { return 0 }
        if index == nil { _ = try load() }
        let time = now()
        return index?.values.lazy.filter { $0.date >= start && $0.date <= end && $0.expiry > time }.count ?? 0
    }

    func replyCount() throws -> Int {
        if index == nil { _ = try load() }
        return index?.values.lazy.filter(\.needsReply).count ?? 0
    }

    private func path(for id: UUID) throws -> URL? {
        if let index { return index[id]?.url }
        return try files()[id]
    }

    func entry(_ id: UUID) throws -> InboxEntry? {
        guard let path = try path(for: id), let e = try read(path, id: id),
              Self.expiry(of: e) > now() else { return nil }
        return e
    }

    private func store(_ entry: InboxEntry, at url: URL) throws {
        try write(entry, to: url)
        index?[entry.id] = Receipt(entry, at: url)
    }

    private func url(for entry: InboxEntry) -> URL {
        directory.appending(path: "\(entry.date.timeIntervalSinceReferenceDate)_\(entry.id.uuidString).json")
    }

    // Retain only short-lived fingerprints in memory, never full packet text.
    private func remember(_ entry: InboxEntry) {
        let key = entry.fingerprint
        recent[key] = max(recent[key] ?? .distantPast, entry.date)
    }

    // There is no suspension point between checking, storing and remembering.
    // Mode and VIP status are taken from one snapshot for each accepted receipt.
    func accept(_ entry: InboxEntry) throws -> InboxPreferences? {
        let time = now()
        if lastSweep.map({ time.timeIntervalSince($0) >= 900 }) ?? true {
            _ = try files()
        }
        recent = recent.filter { abs($0.value.timeIntervalSince(time)) < Self.duplicateWindow }
        if let previous = recent[entry.fingerprint],
           abs(entry.date.timeIntervalSince(previous)) < Self.duplicateWindow { return nil }
        let path = url(for: entry)
        guard entry.date.timeIntervalSinceReferenceDate.isFinite, Self.expiry(of: entry) > time,
              !FileManager.default.fileExists(atPath: path.path) else { return nil }
        let prefs = try preferences()
        try store(entry, at: path)
        remember(entry)
        return prefs
    }

    // Posting to iOS suspends the caller. Recheck only the exact receipt, even on a
    // cold launch where rebuilding the complete index would slow every alert.
    func shouldPresentLive(_ entry: InboxEntry) throws -> Bool {
        let path = url(for: entry)
        guard FileManager.default.fileExists(atPath: path.path),
              let current = try read(path, id: entry.id) else { return false }
        return !current.read && current.snoozedUntil == nil && Self.expiry(of: current) > now()
    }

    func insert(_ e: InboxEntry) throws {
        let existing = try path(for: e.id)
        guard Self.expiry(of: e) > now(), e.date.timeIntervalSinceReferenceDate.isFinite,
              existing == nil else { return }
        try store(e, at: url(for: e))
    }

    private func update(_ ids: Set<UUID>, _ change: (inout InboxEntry) -> Void) throws {
        if index == nil { _ = try load() }
        for id in ids {
            guard let path = index?[id]?.url, let original = try read(path, id: id),
                  Self.expiry(of: original) > now() else { continue }
            var changed = original
            change(&changed)
            if Self.expiry(of: changed) <= now() {
                try remove(id)
            } else if changed != original {
                try store(changed, at: path)
            }
        }
    }

    func setRead(_ ids: Set<UUID>, to value: Bool) throws {
        try update(ids) { $0.read = value }
    }

    // Used only by the explicit, per-app Shortcuts action. Never treat an
    // unrelated app opening as a read receipt or consume future snoozes.
    func acknowledge(_ source: Source, through cutoff: Date) throws -> [InboxEntry] {
        let entries = try load().filter {
            $0.source == source && $0.date <= cutoff && !$0.isSnoozed(at: cutoff)
        }
        // Already-read entries can still have a delivered reminder. Return them for
        // cleanup, but only rewrite and count newly acknowledged previews.
        try setRead(Set(entries.lazy.filter { !$0.read }.map(\.id)), to: true)
        return entries
    }

    func setSaved(_ id: UUID, to value: Bool) throws {
        try update([id]) { $0.saved = value }
    }

    func setNeedsReply(_ id: UUID, to value: Bool) throws {
        try update([id]) { $0.needsReply = value }
    }

    func setSnooze(_ id: UUID, until: Date?) throws {
        try update([id]) { $0.snoozedUntil = until }
    }

    func remove(_ id: UUID) throws {
        if let path = try path(for: id) {
            try FileManager.default.removeItem(at: path)
            index?[id] = nil
        }
    }
}
