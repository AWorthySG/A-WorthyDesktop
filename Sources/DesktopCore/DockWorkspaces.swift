import Foundation

/// Independent of launcher favourites and of the Teach action, which starts a timed session.
public enum DockWorkspace: String, CaseIterable, Sendable {
    case teaching = "Teaching", development = "Development", administration = "Administration"
    case classic = "Classic"

    public static func automatic(desktop: Int?) -> Self {
        switch desktop {
        case 1: .teaching
        case 2: .development
        case 3: .administration
        default: .classic
        }
    }

    public var tools: [WorkspaceTool] {
        switch self {
        case .teaching: [.whiteboard, .pdf, .chrome, .classFolder, .screenshots, .calculator, .teach]
        case .development: [.codex, .chatGPT, .claude, .chrome, .terminal, .github, .finder]
        case .administration: [.whatsapp, .telegram, .mail, .calendar, .drive, .reminders, .finder]
        case .classic: []
        }
    }
}

public enum WorkspaceTool: String, CaseIterable, Sendable {
    case whiteboard = "Whiteboard", pdf = "PDFgear", chrome = "Chrome", classFolder = "Class"
    case screenshots = "Shots", calculator = "Calculator", teach = "Teach"
    case codex = "Codex", chatGPT = "ChatGPT", claude = "Claude", terminal = "Terminal"
    case github = "GitHub", finder = "Finder", whatsapp = "WhatsApp", telegram = "Telegram"
    case mail = "Mail", calendar = "Calendar", drive = "Drive", reminders = "Reminders"

    public var bundleIDs: [String] {
        switch self {
        case .whiteboard: ["com.google.Chrome.app.bjegdhmhbocbmieaadifinpcfmapepil"]
        case .pdf: ["com.pdfeditor.pdfeditormac"]
        case .chrome: ["com.google.Chrome"]
        case .calculator: ["com.apple.calculator"]
        case .codex: ["com.openai.codex"]
        case .chatGPT: ["com.openai.chat"]
        case .claude: ["com.anthropic.claudefordesktop"]
        case .terminal: ["com.apple.Terminal"]
        case .finder: ["com.apple.finder"]
        case .whatsapp: ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]
        case .telegram: ["com.tdesktop.Telegram", "ru.keepcoder.Telegram", "org.telegram.desktop"]
        case .mail: ["com.apple.mail"]
        case .calendar: ["com.apple.iCal"]
        case .reminders: ["com.apple.reminders"]
        case .classFolder, .screenshots, .teach, .drive, .github: []
        }
    }

    public var website: URL? {
        let address: String? = switch self {
        case .github: "https://github.com/"
        case .drive: "https://drive.google.com/drive/my-drive"
        case .chatGPT: "https://chatgpt.com/"
        case .whiteboard: "https://whiteboard.a-worthy.com/"
        case .claude: "https://claude.ai/"
        default: nil
        }
        return address.flatMap(URL.init(string:))
    }
}

public enum DockReadingSize: String, CaseIterable, Sendable {
    case standard = "Standard", large = "Large", extraLarge = "Extra large"

    public var width: CGFloat {
        switch self { case .standard: 108; case .large: 120; case .extraLarge: 132 }
    }

    public var font: CGFloat {
        switch self { case .standard: 16; case .large: 18; case .extraLarge: 20 }
    }

    /// Two shared controls (Shitbox and More), plus the original Bin if installed.
    /// On narrow screens keep the controls and put overflow in More. Never shrink individual captions.
    public func capacity(screenWidth: CGFloat, hasBin: Bool) -> Int {
        let slots = Int(max(0, screenWidth - 48) / (width + 8))
        return min(7, max(0, slots - (hasBin ? 3 : 2)))
    }
}
