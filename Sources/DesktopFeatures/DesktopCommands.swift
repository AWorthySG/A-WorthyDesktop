import Foundation

/// Local, allowlisted phrases only. Text is never sent to a shell or a model.
enum DesktopCommand: Equatable, Sendable {
    case split, saveLayout, restoreLayout, shield(Bool), repair, teach(Int?), stopTeaching
    case documents(Int, String), outputs(Int, Bool, String), duplicates, shelf, favourites, project(String)

    var title: String {
        switch self {
        case .split: "Arrange two windows side by side"
        case .saveLayout: "Remember this desktop’s window layout"
        case .restoreLayout: "Restore this desktop’s window layout"
        case .shield(let on): on ? "Turn on classroom privacy" : "Turn off classroom privacy"
        case .repair: "Restore missing A-Worthy bars"
        case .teach(let length): length.map { "Start teaching for " + String($0) + " minutes" } ?? "Start teaching"
        case .stopTeaching: "End teaching"
        case .documents(let days, let text): (days == 0 ? "Today’s files" : "Yesterday’s files") + (text.isEmpty ? "" : " · " + text)
        case .outputs(let days, let only, let text):
            (days == 0 ? "Today’s " : "Yesterday’s ") + (only ? "Claude outputs" : "AI outputs") + (text.isEmpty ? "" : " · " + text)
        case .duplicates: "Find duplicate downloads"
        case .favourites: "Open favourite files"
        case .shelf: "Open the temporary file shelf"
        case .project(let name): "Resume " + name
        }
    }

    var detail: String {
        switch self {
        case .split, .saveLayout, .restoreLayout: "Uses eligible windows on your active desktop."
        case .repair: "Reattach enabled panels without restarting the Dock."
        case .shield: "Change what A-Worthy shows while presenting."
        case .teach: "Opens lesson apps and hides unrelated apps until you end teaching."
        case .stopTeaching: "Stop the timer and bring back apps hidden by Teach."
        case .project: "Open the apps, folders and links saved in this project."
        case .duplicates: "Check local downloads. No files will be removed."
        default: "Show matching items in A-Worthy Shitbox."
        }
    }

    var needsFiles: Bool {
        switch self {
        case .documents, .outputs, .duplicates, .shelf, .favourites: true
        default: false
        }
    }

    static let examples = [
        "open today’s economics worksheets", "show yesterday’s Claude outputs", "find duplicate downloads",
        "show today’s AI outputs", "open shelf", "open favourites", "arrange windows side by side",
        "save window layout", "restore window layout", "start teaching for 90 minutes", "end teaching",
        "privacy on", "privacy off", "repair bars"
    ]

    static func parse(_ input: String, projects: [String] = []) -> Self? {
        guard input.utf8.count < 512 else { return nil }
        let tokens = input.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let phrase = tokens.joined(separator: " ")
        switch phrase {
        case "arrange windows side by side", "split windows", "tile windows", "side by side": return .split
        case "save window layout", "save layout", "remember layout": return .saveLayout
        case "restore window layout", "restore layout": return .restoreLayout
        case "privacy on", "privacy mode on", "classroom privacy on": return .shield(true)
        case "privacy off", "privacy mode off", "classroom privacy off": return .shield(false)
        case "repair bars", "restore bars": return .repair
        case "start teaching", "start lesson": return .teach(nil)
        case "stop teaching", "end teaching", "end lesson": return .stopTeaching
        case "duplicate downloads", "find duplicates", "find duplicate downloads": return .duplicates
        case "open shelf", "show shelf", "file shelf": return .shelf
        case "open favourites", "open favorites", "favourite files": return .favourites
        default: break
        }
        if tokens.count == 5, tokens.prefix(3).elementsEqual(["start","teaching","for"]),
           ["min","mins","minute","minutes"].contains(tokens[4]),
           let n = Int(tokens[3]), (1...480).contains(n) { return .teach(n) }
        guard let verb = tokens.first, ["open", "show", "resume", "find"].contains(verb) else { return nil }
        let target = tokens.dropFirst().joined(separator: " ")
        if let p = projects.first(where: {
            let name = $0.lowercased().replacingOccurrences(of: "’", with: "'")
            return name == target || name + " development" == target
        }) { return .project(p) }
        guard verb != "resume", tokens.count >= 3 else { return nil }
        let days: Int
        switch tokens[1] {
        case "today", "today's": days = 0
        case "yesterday", "yesterday's": days = 1
        default: return nil
        }
        var terms = Array(tokens.dropFirst(2))
        if let last = terms.last, ["outputs", "output"].contains(last) {
            terms.removeLast()
            let claude = terms.contains("claude") && !terms.contains("chatgpt")
            terms.removeAll { ["claude","ai","and"].contains($0) }
            return .outputs(days, claude, terms.joined(separator: " "))
        }
        if let last = terms.last, ["documents", "files"].contains(last) { terms.removeLast() }
        return .documents(days, terms.joined(separator: " "))
    }
}
