import AppKit
import DesktopCore
import EventKit
import Security

/// Keeps the Anthropic API key in the login Keychain, never in the preferences file.
enum AssistantKeychain {
    private static let service = "sg.aworthy.desktop.anthropic"
    private static let account = "api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> String? {
        var item: CFTypeRef?
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) throws {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// One line in the assistant's conversation, as shown in the launcher.
public struct AssistantEntry: Identifiable, Equatable {
    public enum Kind: Equatable { case user, assistant, action, failure }
    public let id = UUID()
    public let kind: Kind
    public let text: String
}

/// Runs the conversation with Claude and the actions it asks for. Changes wait for the user's approval.
@MainActor
public final class AssistantSession: ObservableObject {
    public struct Approval: Identifiable {
        public let id = UUID()
        public let summary: String
        fileprivate let decide: (Bool) -> Void
    }

    @Published public private(set) var entries: [AssistantEntry] = []
    @Published public private(set) var working = false
    @Published public private(set) var approval: Approval?

    /// Stops a runaway loop; a normal request needs three or four turns.
    static let maxTurns = 12

    private weak var controller: DesktopFeaturesController?
    /// Where the key and the HTTP session come from; tests swap them for stand-ins.
    var readKey: () -> String? = { AssistantKeychain.read() }
    var urlSession: URLSession = .shared
    private var messages: [[String: Any]] = []
    private var task: Task<Void, Never>?

    init(controller: DesktopFeaturesController) {
        self.controller = controller
    }

    public func send(_ text: String) {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !working else { return }
        guard let key = readKey(), !key.isEmpty else {
            entries.append(AssistantEntry(kind: .failure, text: "Add your Anthropic API key in A-Worthy Desktop › Companion › Assistant first."))
            return
        }
        entries.append(AssistantEntry(kind: .user, text: request))
        messages.append(["role": "user", "content": request])
        working = true
        task = Task { [weak self] in
            await self?.run(key: key)
            self?.working = false
        }
    }

    public func stop() {
        task?.cancel()
        approval?.decide(false)
        approval = nil
        working = false
    }

    public func reset() {
        stop()
        entries = []
        messages = []
    }

    private func run(key: String) async {
        for _ in 0..<Self.maxTurns {
            guard !Task.isCancelled, let controller else { return }
            let system = AssistantRequest.systemPrompt(now: Date(), modes: controller.modes.map(\.name),
                                                       home: URL.homeDirectory.path)
            let reply: AssistantReply
            do {
                reply = try await Self.request(AssistantRequest.body(system: system, messages: messages), key: key,
                                               session: urlSession)
            } catch {
                if !Task.isCancelled { entries.append(AssistantEntry(kind: .failure, text: error.localizedDescription)) }
                // Drop the unanswered user turn so the next request starts from a valid conversation.
                if messages.last?["role"] as? String == "user" { messages.removeLast() }
                return
            }
            messages.append(["role": "assistant", "content": reply.content])
            if !reply.text.isEmpty { entries.append(AssistantEntry(kind: .assistant, text: reply.text)) }
            switch reply.stopReason {
            case "tool_use":
                var results: [[String: Any]] = []
                for call in reply.toolCalls {
                    let outcome = await perform(call)
                    results.append(AssistantReply.toolResult(id: call.id, text: outcome.text, isError: outcome.failed))
                }
                messages.append(["role": "user", "content": results])
            case "refusal":
                entries.append(AssistantEntry(kind: .failure, text: (reply.refusalExplanation ?? "Claude declined this request.")
                                              + " The conversation starts fresh from here."))
                messages = []
                return
            case "max_tokens":
                entries.append(AssistantEntry(kind: .failure, text: "The reply was cut off. Try a shorter request."))
                return
            default:
                return
            }
        }
        entries.append(AssistantEntry(kind: .failure, text: "Stopped after \(Self.maxTurns) steps. Try a more specific request."))
    }

    private static func request(_ body: [String: Any], key: String, session: URLSession) async throws -> AssistantReply {
        var request = URLRequest(url: AssistantRequest.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        for (name, value) in AssistantRequest.headers(apiKey: key) { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for attempt in 0..<3 {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Retry rate limits, overload and server errors with a short wait, as the official SDKs do.
            if [408, 409, 429, 500, 502, 503, 504, 529].contains(status), attempt < 2 {
                let wait = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? Double(2 << attempt)
                try await Task.sleep(for: .seconds(min(wait, 20)))
                continue
            }
            if status == 401 { throw AssistantFailure.badKey }
            return try AssistantReply.parse(data)
        }
        throw AssistantFailure.busy
    }

    enum AssistantFailure: LocalizedError {
        case badKey, busy
        var errorDescription: String? {
            switch self {
            case .badKey: "Anthropic rejected the API key. Check it in Companion › Assistant."
            case .busy: "Claude is busy right now. Try again in a minute."
            }
        }
    }

    private func perform(_ call: AssistantToolCall) async -> (text: String, failed: Bool) {
        guard let tool = call.tool, let controller else { return ("Unknown tool \(call.name).", true) }
        let home = URL.homeDirectory.path
        do {
            if tool.needsApproval {
                let summary = try AssistantActions.describe(tool, call.input, home: home)
                guard await askApproval(summary) else {
                    entries.append(AssistantEntry(kind: .action, text: "Declined: " + summary))
                    return ("The user declined this action.", false)
                }
            }
            let result = try await AssistantActions.run(tool, call.input, home: home, controller: controller)
            if let note = result.note { entries.append(AssistantEntry(kind: .action, text: note)) }
            return (result.text, false)
        } catch {
            entries.append(AssistantEntry(kind: .action, text: "Couldn’t \(call.name.replacingOccurrences(of: "_", with: " ")): \(error.localizedDescription)"))
            return (error.localizedDescription, true)
        }
    }

    private func askApproval(_ summary: String) async -> Bool {
        await withCheckedContinuation { continuation in
            var decided = false
            approval = Approval(summary: summary) { [weak self] allowed in
                guard !decided else { return }
                decided = true
                self?.approval = nil
                continuation.resume(returning: allowed)
            }
        }
    }

    public func decide(_ allowed: Bool) {
        approval?.decide(allowed)
    }
}

/// The assistant's actions. Inputs are checked by AssistantPolicy before anything runs.
@MainActor
enum AssistantActions {
    struct Result {
        let text: String
        /// A line for the conversation, for actions the user should see.
        var note: String?
    }

    enum Failure: LocalizedError {
        case exists(String), unknownMode(String), unknownShortcut(String), shortcutFailed(String), endBeforeStart

        var errorDescription: String? {
            switch self {
            case .exists(let name): "“\(name)” already exists there."
            case .unknownMode(let name): "There is no work mode called “\(name)”."
            case .unknownShortcut(let name): "There is no Shortcut called “\(name)”."
            case .shortcutFailed(let message): "The Shortcut failed: \(message)"
            case .endBeforeStart: "The event must end after it starts."
            }
        }
    }

    static func describe(_ tool: AssistantTool, _ input: [String: String], home: String) throws -> String {
        func path(_ key: String) -> String {
            AssistantPolicy.resolve(input[key] ?? "", home: home).path.replacingOccurrences(of: home, with: "~")
        }
        switch tool {
        case .addReminder:
            let due = try AssistantPolicy.date(input["due"] ?? "")
            return "Add reminder “\(input["title"] ?? "")”" + (due.map { ", due " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
        case .createEvent:
            let start = try AssistantPolicy.date(input["start"] ?? "")
            return "Add event “\(input["title"] ?? "")”" + (start.map { " on " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
        case .createFolder: return "Create folder “\(input["name"] ?? "")” in \(path("parent"))"
        case .moveItem: return "Move \(path("source")) into \(path("destination_folder"))"
        case .runShortcut: return "Run the Shortcut “\(input["name"] ?? "")”"
        default: return tool.rawValue
        }
    }

    static func run(_ tool: AssistantTool, _ input: [String: String], home: String,
                    controller: DesktopFeaturesController) async throws -> Result {
        let value = { (key: String) in input[key] ?? "" }
        let shortHome = { (url: URL) in url.path.replacingOccurrences(of: home, with: "~") }
        switch tool {
        case .searchFiles:
            let hits = await SpotlightSearcher.results(for: value("query"), limit: 15)
            guard !hits.isEmpty else { return Result(text: "No matches.") }
            return Result(text: hits.map { "\($0.name) | \($0.category.title) | \($0.url.path)" }.joined(separator: "\n"))

        case .listFolder:
            let folder = try AssistantPolicy.openable(value("path"), home: home)
            let items = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            let lines = items.prefix(200).map { item in
                ((try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? "folder | " : "file | ")
                    + item.lastPathComponent
            }
            return Result(text: lines.isEmpty ? "The folder is empty." : lines.sorted().joined(separator: "\n"))

        case .listStudentFolders:
            controller.refreshStudentFolders()
            let folders = controller.studentFolders.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            guard !folders.isEmpty else { return Result(text: "No student folders are set up.") }
            return Result(text: folders.map { "\($0.key) | \($0.value.path)" }.joined(separator: "\n"))

        case .todayAgenda:
            let agenda = controller.agendaSnapshot
            guard controller.agendaVisible else { return Result(text: "Today is turned off in A-Worthy Desktop, so the calendar can't be read.") }
            let events = agenda.events.sorted { $0.start < $1.start }.map { event in
                (event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened) + "–"
                    + event.end.formatted(date: .omitted, time: .shortened)) + " | " + event.title
                    + (event.joinURL.map { " | link " + $0.absoluteString } ?? "")
            }
            let tasks = agenda.todayTasks(at: Date(), limit: 20).map { "Reminder | " + $0.title }
            let lines = events + tasks
            return Result(text: lines.isEmpty ? "Nothing on the calendar or in Reminders today." : lines.joined(separator: "\n"))

        case .openItem:
            let target = try AssistantPolicy.openable(value("target"), home: home)
            controller.openSearchResult(target)
            if let error = controller.lastError { throw NSError(domain: "AWorthy", code: 1, userInfo: [NSLocalizedDescriptionKey: error]) }
            return Result(text: "Opened.", note: "Opened " + (target.isFileURL ? target.lastPathComponent : target.host ?? "the page"))

        case .revealInFinder:
            let target = try AssistantPolicy.openable(value("path"), home: home)
            controller.revealInFinder(target)
            return Result(text: "Shown in Finder.", note: "Showed \(target.lastPathComponent) in Finder")

        case .switchWorkMode:
            guard let mode = controller.modes.first(where: { $0.name.caseInsensitiveCompare(value("mode")) == .orderedSame })
            else { throw Failure.unknownMode(value("mode")) }
            controller.activateMode(mode.id)
            return Result(text: "Switched to \(mode.name).", note: "Switched to \(mode.name) mode")

        case .addReminder:
            let reminder = QuickReminder(title: String(value("title").prefix(200)), due: try AssistantPolicy.date(value("due")))
            try controller.agenda.addReminder(reminder)
            return Result(text: "Reminder added.", note: "Added reminder “\(reminder.title)”")

        case .createEvent:
            guard let start = try AssistantPolicy.date(value("start")), let end = try AssistantPolicy.date(value("end")) else {
                throw AssistantPolicy.Rejection.invalidDate(value("start"))
            }
            guard end > start else { throw Failure.endBeforeStart }
            try controller.agenda.addEvent(title: String(value("title").prefix(200)), start: start, end: end, notes: value("notes"))
            return Result(text: "Event added.", note: "Added event “\(value("title"))”")

        case .createFolder:
            let parent = try AssistantPolicy.changeablePath(value("parent"), home: home, mustBeFolder: true)
            let name = try AssistantPolicy.folderName(value("name"))
            let folder = parent.appending(path: name, directoryHint: .isDirectory)
            guard !FileManager.default.fileExists(atPath: folder.path) else { throw Failure.exists(name) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            return Result(text: "Created \(folder.path).", note: "Created folder \(shortHome(folder))")

        case .moveItem:
            let source = try AssistantPolicy.changeablePath(value("source"), home: home)
            let folder = try AssistantPolicy.changeablePath(value("destination_folder"), home: home, mustBeFolder: true)
            let destination = folder.appending(path: source.lastPathComponent)
            guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists(source.lastPathComponent) }
            try FileManager.default.moveItem(at: source, to: destination)
            return Result(text: "Moved to \(destination.path).", note: "Moved \(source.lastPathComponent) to \(shortHome(folder))")

        case .runShortcut:
            let output = try await Shortcuts.run(value("name"), input: value("input"))
            return Result(text: output.isEmpty ? "The Shortcut finished." : "The Shortcut returned:\n" + output,
                          note: "Ran the Shortcut “\(value("name"))”")
        }
    }
}

/// Runs the user's Apple Shortcuts through the `shortcuts` command that ships with macOS.
enum Shortcuts {
    static let tool = URL(fileURLWithPath: "/usr/bin/shortcuts")

    static func run(_ name: String, input: String) async throws -> String {
        let names = try await execute(["list"]).components(separatedBy: .newlines)
        guard names.contains(name) else { throw AssistantActions.Failure.unknownShortcut(name) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "aworthy-shortcut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var arguments = ["run", name, "--output-path", folder.appending(path: "output.txt").path]
        if !input.isEmpty {
            let file = folder.appending(path: "input.txt")
            try Data(input.utf8).write(to: file)
            arguments += ["--input-path", file.path]
        }
        _ = try await execute(arguments)
        let output = (try? String(contentsOf: folder.appending(path: "output.txt"), encoding: .utf8)) ?? ""
        return String(output.prefix(4000))
    }

    /// Runs `shortcuts` with the arguments as separate values, so names are never read by a shell.
    private static func execute(_ arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let output = Pipe(), errors = Pipe()
            process.executableURL = tool
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = errors
            process.terminationHandler = { finished in
                let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if finished.terminationStatus == 0 {
                    continuation.resume(returning: text)
                } else {
                    let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    continuation.resume(throwing: AssistantActions.Failure.shortcutFailed(String(message.prefix(300))))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
