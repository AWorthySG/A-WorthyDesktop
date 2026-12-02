import Foundation

// Rules behind the launcher's Spotlight search: the calculator, ranking, result groups and web search.
// The Spotlight index itself is queried with NSMetadataQuery in DesktopFeatures.

/// Evaluates arithmetic typed into the launcher, like Spotlight's calculator.
/// Supports + - * / ^ %, parentheses, ×, ÷, implicit multiplication such as 2(3+4) or 2pi,
/// the constants pi and e, and sqrt, sin, cos, tan, asin, acos, atan, ln, log, abs, round, floor and ceil.
/// Trigonometry uses radians, as Spotlight does.
public enum SpotlightCalculator {
    public enum Failure: Error, Equatable { case notMath, invalid }

    /// The value of `text`, or nil when the text is not a calculation. Plain numbers are not calculations.
    public static func evaluate(_ text: String) -> Double? {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.count <= 200, source.contains(where: { "+-*/^%×÷(".contains($0) }) || startsWithFunction(source)
                || source.range(of: #"^[0-9.]+\s*(pi|π|e)$"#, options: [.regularExpression, .caseInsensitive]) != nil,
              source.contains(where: \.isNumber) || source.lowercased().contains("pi") else { return nil }
        var parser = Parser(source)
        guard let value = try? parser.parse(), value.isFinite else { return nil }
        return value
    }

    /// Spotlight-style result text: up to 10 significant digits, no trailing zeros, grouping separators.
    public static func format(_ value: Double, locale: Locale = .current) -> String {
        if abs(value) >= 1e15 || (abs(value) < 1e-9 && value != 0) {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...10)).locale(locale))
        }
        let rounded = (value * 1e10).rounded() / 1e10
        return rounded.formatted(.number.precision(.significantDigits(1...15)).locale(locale))
    }

    private static let functions = ["sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "ln", "log", "abs",
                                    "round", "floor", "ceil"]

    private static func startsWithFunction(_ text: String) -> Bool {
        functions.contains { text.lowercased().hasPrefix($0 + "(") }
    }

    private struct Parser {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) {
            characters = Array(text.lowercased().replacingOccurrences(of: "×", with: "*")
                .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "π", with: "pi")
                .filter { !$0.isWhitespace && $0 != "," })
        }

        mutating func parse() throws -> Double {
            let value = try expression()
            guard index == characters.count else { throw Failure.invalid }
            return value
        }

        private var current: Character? { index < characters.count ? characters[index] : nil }

        private mutating func expression() throws -> Double {
            var value = try term()
            while let symbol = current, symbol == "+" || symbol == "-" {
                index += 1
                let right = try term()
                value = symbol == "+" ? value + right : value - right
            }
            return value
        }

        private mutating func term() throws -> Double {
            var value = try unary()
            while true {
                if let symbol = current, "*/%".contains(symbol) {
                    index += 1
                    let right = try unary()
                    switch symbol {
                    case "*": value *= right
                    case "/": value /= right
                    default: value = value.truncatingRemainder(dividingBy: right)
                    }
                } else if let symbol = current, symbol == "(" || symbol.isLetter {
                    value *= try unary()   // implicit multiplication: 2(3+4), 2pi
                } else {
                    return value
                }
            }
        }

        private mutating func unary() throws -> Double {
            if current == "-" { index += 1; return -(try unary()) }
            if current == "+" { index += 1; return try unary() }
            return try power()
        }

        private mutating func power() throws -> Double {
            let base = try primary()
            guard current == "^" else { return base }
            index += 1
            return pow(base, try unary())   // right-associative: 2^3^2 = 2^9
        }

        private mutating func primary() throws -> Double {
            guard let symbol = current else { throw Failure.invalid }
            if symbol == "(" {
                index += 1
                let value = try expression()
                guard current == ")" else { throw Failure.invalid }
                index += 1
                return value
            }
            if symbol.isNumber || symbol == "." {
                let start = index
                while let digit = current, digit.isNumber || digit == "." { index += 1 }
                guard let value = Double(String(characters[start..<index])) else { throw Failure.invalid }
                return value
            }
            if symbol.isLetter {
                let start = index
                while let letter = current, letter.isLetter { index += 1 }
                let name = String(characters[start..<index])
                switch name {
                case "pi": return .pi
                case "e": return M_E
                default:
                    guard current == "(" else { throw Failure.invalid }
                    let argument = try primary()
                    switch name {
                    case "sqrt": return sqrt(argument)
                    case "sin": return sin(argument)
                    case "cos": return cos(argument)
                    case "tan": return tan(argument)
                    case "asin": return asin(argument)
                    case "acos": return acos(argument)
                    case "atan": return atan(argument)
                    case "ln": return log(argument)
                    case "log": return log10(argument)
                    case "abs": return abs(argument)
                    case "round": return argument.rounded()
                    case "floor": return floor(argument)
                    case "ceil": return ceil(argument)
                    default: throw Failure.invalid
                    }
                }
            }
            throw Failure.invalid
        }
    }
}

/// The groups Spotlight shows results in, in its order.
public enum SpotlightCategory: Int, CaseIterable, Comparable, Sendable {
    case applications, systemSettings, folders, documents, pdfs, presentations, spreadsheets, images, movies, music,
         webPages, other

    public var title: String {
        switch self {
        case .applications: "Applications"
        case .systemSettings: "System Settings"
        case .folders: "Folders"
        case .documents: "Documents"
        case .pdfs: "PDF Documents"
        case .presentations: "Presentations"
        case .spreadsheets: "Spreadsheets"
        case .images: "Images"
        case .movies: "Movies"
        case .music: "Music"
        case .webPages: "Web Pages"
        case .other: "Other"
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The group for a Spotlight content type tree (`kMDItemContentTypeTree`), most specific first.
    public static func from(contentTypes: [String]) -> SpotlightCategory {
        let types = Set(contentTypes)
        if types.contains("com.apple.application-bundle") || types.contains("com.apple.application") { return .applications }
        if types.contains("com.apple.systempreference.prefpane") || types.contains("com.apple.systempreference.extension") {
            return .systemSettings
        }
        if types.contains("public.folder") && !types.contains("com.apple.package") { return .folders }
        if types.contains("com.adobe.pdf") { return .pdfs }
        if types.contains("public.presentation") || types.contains("com.apple.keynote.key")
            || types.contains("org.openxmlformats.presentationml.presentation") { return .presentations }
        if types.contains("public.spreadsheet") || types.contains("com.apple.iwork.numbers.sffnumbers")
            || types.contains("org.openxmlformats.spreadsheetml.sheet") { return .spreadsheets }
        if types.contains("public.image") { return .images }
        if types.contains("public.movie") || types.contains("public.video") { return .movies }
        if types.contains("public.audio") { return .music }
        if types.contains("public.html") || types.contains("com.apple.web-internet-location") { return .webPages }
        if types.contains("public.text") || types.contains("public.composite-content") || types.contains("public.content") {
            return .documents
        }
        return .other
    }
}

/// Orders Spotlight results so the best match becomes the Top Hit.
public enum SpotlightRanking {
    /// Whether every word of a search of two or more words appears in the name, ignoring separators.
    static func containsEveryWord(of search: String, in name: String) -> Bool {
        let words = search.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        guard words.count >= 2 else { return false }
        return words.allSatisfy { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Higher is better: an exact name match, then names that start with the query, then a word in the name
    /// that starts with it, then names that contain it, then matches found only in the file's contents.
    /// Recent use breaks ties within each band, and applications get a small boost, as in Spotlight.
    public static func score(name: String, query: String, lastUsed: Date?, isApplication: Bool, now: Date = Date()) -> Double {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let bare = (name as NSString).deletingPathExtension
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return 0 }
        var band: Double
        if bare.compare(search, options: options) == .orderedSame || name.compare(search, options: options) == .orderedSame {
            band = 5
        } else if bare.range(of: search, options: options.union(.anchored)) != nil {
            band = 4
        } else if bare.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .contains(where: { $0.range(of: search, options: options.union(.anchored)) != nil }) {
            band = 3
        } else if bare.range(of: search, options: options) != nil {
            band = 2
        } else if Self.containsEveryWord(of: search, in: bare) {
            band = 2.5   // "9570 P1 2026" matches "Econ_9570_P1_2026"
        } else {
            band = 1
        }
        if isApplication { band += 0.5 }
        // Recency adds up to just under one band: used today ≈ 0.99, a year ago ≈ 0.
        let age = lastUsed.map { max(0, now.timeIntervalSince($0)) / 86_400 } ?? 10_000
        return band + 0.99 / (1 + age / 30)
    }
}

public enum SpotlightWeb {
    /// A web search for the query.
    public static func searchURL(for query: String) -> URL? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var parts = URLComponents(string: "https://www.google.com/search")
        parts?.queryItems = [URLQueryItem(name: "q", value: text)]
        return parts?.url
    }

    /// The query typed as a web address, such as "lms.example.com", or nil.
    public static func address(in query: String) -> URL? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("."), !text.contains(" "), !text.hasPrefix("."), !text.hasSuffix("."),
              text.range(of: #"^[0-9.\s+\-*/^%()]+$"#, options: .regularExpression) == nil
        else { return nil }
        return try? LauncherShortcut.normalizedWebAddress(text)
    }
}
