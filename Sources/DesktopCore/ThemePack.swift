import Foundation

public enum ThemeAppearance: String, Codable, CaseIterable, Sendable {
    case light, dark
}

public struct ThemeColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let opacity: Double

    public init?(_ cssValue: String) {
        let value = cssValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            let digits = value.dropFirst()
            guard digits.utf8.allSatisfy(Self.isHexDigit),
                  digits.count == 6 || digits.count == 8,
                  let bits = UInt32(digits, radix: 16) else { return nil }
            let rgba = digits.count == 8 ? bits : (bits << 8) | 0xff
            red = Double((rgba >> 24) & 0xff) / 255
            green = Double((rgba >> 16) & 0xff) / 255
            blue = Double((rgba >> 8) & 0xff) / 255
            opacity = Double(rgba & 0xff) / 255
        } else {
            guard value.hasPrefix("rgba("), value.hasSuffix(")") else { return nil }
            let fields = value.dropFirst(5).dropLast().split(separator: ",", omittingEmptySubsequences: false)
            let numbers = fields.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard fields.count == 4, numbers.count == 4,
                  numbers.prefix(3).allSatisfy({ (0...255).contains($0) }),
                  (0...1).contains(numbers[3]) else { return nil }
            red = numbers[0] / 255
            green = numbers[1] / 255
            blue = numbers[2] / 255
            opacity = numbers[3]
        }
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

public struct ThemePalette: Codable, Equatable, Sendable {
    public let colors: [String: String]

    public init(colors: [String: String]) {
        self.colors = colors
    }

    public subscript(_ token: String) -> ThemeColor? {
        colors[token].flatMap(ThemeColor.init)
    }
}

public struct ThemePack: Codable, Equatable, Sendable {
    public static let manifestName = "theme.json"
    public static let requiredTokens: Set<String> = [
        "bg", "bg-sidebar", "bg-card", "bg-muted", "text", "text-sec",
        "ink", "ink-shadow", "accent", "accent-ink"
    ]

    public let version: Int
    public let id: String
    public let name: String
    public let light: ThemePalette
    public let dark: ThemePalette
    public let assets: [String: String]

    public init(id: String, name: String, light: ThemePalette, dark: ThemePalette, assets: [String: String] = [:]) {
        version = 1
        self.id = id
        self.name = name
        self.light = light
        self.dark = dark
        self.assets = assets
    }

    private enum CodingKeys: String, CodingKey {
        case version, id, name, light, dark, assets
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        light = try values.decode(ThemePalette.self, forKey: .light)
        dark = try values.decode(ThemePalette.self, forKey: .dark)
        assets = try values.decodeIfPresent([String: String].self, forKey: .assets) ?? [:]
    }

    public func palette(for appearance: ThemeAppearance) -> ThemePalette {
        appearance == .light ? light : dark
    }

    public func validate() throws {
        guard version == 1 else { throw ThemePackError.unsupportedVersion(version) }
        guard Self.isIdentifier(id), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 120, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw ThemePackError.invalidIdentity
        }
        for appearance in ThemeAppearance.allCases {
            let palette = palette(for: appearance)
            guard palette.colors.count <= 256 else { throw ThemePackError.tooManyTokens }
            for token in Self.requiredTokens.sorted() where palette[token] == nil {
                throw ThemePackError.invalidColor(appearance, token)
            }
            for (token, value) in palette.colors where !Self.isIdentifier(token) || ThemeColor(value) == nil {
                throw ThemePackError.invalidColor(appearance, token)
            }
        }
        guard assets.count <= 48 else { throw ThemePackError.tooManyAssets }
        for (key, path) in assets {
            guard Self.isIdentifier(key), Self.isRelativeFilePath(path) else {
                throw ThemePackError.invalidAsset(key)
            }
        }
    }

    public static func load(from directory: URL) throws -> ThemePack {
        let manifest = try checkedFile(manifestName, in: directory, maximumBytes: 256 * 1024)
        let pack = try JSONDecoder().decode(ThemePack.self, from: Data(contentsOf: manifest.url))
        try pack.validate()
        var total = 0
        for (key, path) in pack.assets {
            let asset = try checkedAsset(path, key: key, in: directory)
            total += asset.size
            guard total <= 128 * 1024 * 1024 else { throw ThemePackError.assetsTooLarge }
        }
        return pack
    }

    public func assetURL(_ key: String, in directory: URL) throws -> URL? {
        guard let path = assets[key] else { return nil }
        return try Self.checkedAsset(path, key: key, in: directory).url
    }

    private static func checkedAsset(_ path: String, key: String, in directory: URL) throws -> (url: URL, size: Int) {
        do {
            let file = try checkedFile(path, in: directory, maximumBytes: 48 * 1024 * 1024)
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            let signature = [UInt8](try handle.read(upToCount: 32) ?? Data())
            guard isImage(signature, extension: file.url.pathExtension.lowercased()) else {
                throw ThemePackError.invalidAsset(key)
            }
            return file
        } catch {
            throw ThemePackError.invalidAsset(key)
        }
    }

    private static func checkedFile(_ path: String, in directory: URL, maximumBytes: Int) throws -> (url: URL, size: Int) {
        guard directory.isFileURL, isRelativeFilePath(path) else { throw ThemePackError.invalidFile(path) }
        var url = directory.standardizedFileURL.resolvingSymlinksInPath()
        for component in path.split(separator: "/") {
            url.appendPathComponent(String(component))
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink == false else { throw ThemePackError.invalidFile(path) }
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, (1...maximumBytes).contains(size) else {
            throw ThemePackError.invalidFile(path)
        }
        return (url, size)
    }

    private static func isImage(_ bytes: [UInt8], extension fileExtension: String) -> Bool {
        switch fileExtension {
        case "png":
            return bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        case "jpeg", "jpg":
            return bytes.starts(with: [0xff, 0xd8, 0xff])
        case "webp":
            guard bytes.count >= 16, bytes.starts(with: "RIFF".utf8),
                  bytes[8..<12].elementsEqual("WEBP".utf8) else { return false }
            return ["VP8 ", "VP8L", "VP8X"].contains(String(decoding: bytes[12..<16], as: UTF8.self))
        case "gif":
            return bytes.starts(with: "GIF87a".utf8) || bytes.starts(with: "GIF89a".utf8)
        case "tif", "tiff":
            return bytes.starts(with: [0x49, 0x49, 0x2a, 0x00]) || bytes.starts(with: [0x4d, 0x4d, 0x00, 0x2a])
        case "heic", "heif":
            guard bytes.count >= 12, bytes[4..<8].elementsEqual("ftyp".utf8) else { return false }
            let majorBrand = String(decoding: bytes[8..<12], as: UTF8.self)
            return ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(majorBrand)
        default:
            return false
        }
    }

    private static func isIdentifier(_ identifier: String) -> Bool {
        (1...80).contains(identifier.utf8.count) && identifier.utf8.allSatisfy {
            (48...57).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func isRelativeFilePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 1024, !path.contains("\\"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }
}

public enum ThemePackError: LocalizedError, Sendable {
    case unsupportedVersion(Int)
    case invalidIdentity
    case tooManyTokens
    case invalidColor(ThemeAppearance, String)
    case tooManyAssets
    case invalidAsset(String)
    case invalidFile(String)
    case assetsTooLarge

    public var errorDescription: String? {
        switch self {
        case let .unsupportedVersion(version): "Theme format version \(version) is unsupported."
        case .invalidIdentity: "The theme needs a name and a lowercase identifier."
        case .tooManyTokens: "The color palette has too many tokens."
        case let .invalidColor(appearance, role): "Missing or invalid \(appearance.rawValue) color for \(role)."
        case .tooManyAssets: "The theme declares too many assets."
        case let .invalidAsset(asset): "The theme asset \(asset) must be a supported image inside the pack."
        case let .invalidFile(file): "The theme file \(file) is missing, too large or unsafe to read."
        case .assetsTooLarge: "The theme pack's assets exceed 128 MB."
        }
    }
}
