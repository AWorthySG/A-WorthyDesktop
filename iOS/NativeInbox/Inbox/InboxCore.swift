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

struct InboxEntry: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let source: Source
    let title: String
    let subtitle: String
    let body: String
    let date: Date
    var read: Bool
    var saved: Bool

    init(id: UUID = UUID(), source: Source, title: String, subtitle: String, body: String,
         date: Date = Date(), read: Bool = false, saved: Bool = false) {
        self.id = id
        self.source = source
        self.title = Self.clean(title, limit: 96)
        self.subtitle = Self.clean(subtitle, limit: 120)
        self.body = Self.clean(body, limit: 240)
        self.date = date
        self.read = read
        self.saved = saved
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
    private let directory: URL
    private let now: @Sendable () -> Date

    init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    // The timestamp allows expiry on every access without reading private text.
    // This also expires saved items and unreadable records.
    private func files() throws -> [UUID: URL] {
        var folder = directory
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
        let cutoff = now().timeIntervalSinceReferenceDate - Self.lifetime
        var index = [UUID: URL]()
        for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where file.pathExtension == "json" {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 2, let stamp = Double(parts[0]), stamp.isFinite,
                  let id = UUID(uuidString: String(parts[1])) else { continue }
            if stamp <= cutoff {
                try fm.removeItem(at: file)
            } else {
                index[id] = file
            }
        }
        return index
    }

    private func read(_ url: URL, id: UUID) throws -> InboxEntry? {
        let data = try Data(contentsOf: url)
        // A malformed record must not block independent new arrivals.
        guard let entry = try? JSONDecoder().decode(InboxEntry.self, from: data),
              entry.id == id, entry.date > now().addingTimeInterval(-Self.lifetime) else { return nil }
        return entry
    }

    private func write(_ entry: InboxEntry, to url: URL) throws {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        // Shortcuts can receive events while the iPhone is locked.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(entry).write(to: url, options: options)
    }

    func load() throws -> [InboxEntry] {
        try files().compactMap { try read($0.value, id: $0.key) }.sorted {
            $0.date == $1.date ? $0.id.uuidString > $1.id.uuidString : $0.date > $1.date
        }
    }

    func insert(_ e: InboxEntry) throws {
        let existing = try files()[e.id]
        guard e.date > now().addingTimeInterval(-Self.lifetime), e.date.timeIntervalSinceReferenceDate.isFinite,
              existing == nil else { return }
        let filename = "\(e.date.timeIntervalSinceReferenceDate)_\(e.id.uuidString).json"
        try write(e, to: directory.appending(path: filename))
    }

    private func update(_ ids: Set<UUID>, _ change: (inout InboxEntry) -> Void) throws {
        let index = try files()
        for id in ids {
            guard let path = index[id], let original = try read(path, id: id) else { continue }
            var changed = original
            change(&changed)
            if changed != original { try write(changed, to: path) }
        }
    }

    func setRead(_ ids: Set<UUID>, to value: Bool) throws {
        try update(ids) { $0.read = value }
    }

    func setSaved(_ id: UUID, to value: Bool) throws {
        try update([id]) { $0.saved = value }
    }

    func remove(_ id: UUID) throws {
        if let path = try files()[id] { try FileManager.default.removeItem(at: path) }
    }
}
