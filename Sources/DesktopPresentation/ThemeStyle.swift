import AppKit
import CoreText
import DesktopCore
import SwiftUI

public enum AppearanceChoice: String, CaseIterable, Codable, Identifiable, Sendable {
    case system, light, dark

    public var id: Self { self }
    public var title: String { rawValue.capitalized }

    public func resolve(_ system: ColorScheme) -> ThemeAppearance {
        switch self {
        case .system: system == .dark ? .dark : .light
        case .light: .light
        case .dark: .dark
        }
    }
}

public struct ThemeStyle {
    public let palette: ThemePalette
    public let appearance: ThemeAppearance

    public init(palette: ThemePalette, appearance: ThemeAppearance) {
        self.palette = palette
        self.appearance = appearance
    }

    public func color(_ key: String) -> Color {
        Color(nsColor: appKitColor(key))
    }

    public func appKitColor(_ key: String) -> NSColor {
        let fallback = BuiltInTheme.pack.palette(for: appearance)[key]
        guard let value = palette[key] ?? fallback else { return .clear }
        return NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: value.opacity)
    }
}

public enum BuiltInTheme {
    public static let pack = ThemePack(
        id: "a-worthy",
        name: "A-Worthy Education",
        light: ThemePalette(colors: [
            "bg": "#FAF6EE", "bg-sidebar": "#F3EDE0", "bg-card": "#FFFFFF", "bg-muted": "#F5F0E6",
            "text": "#1C1B19", "text-sec": "#6B6760", "ink": "#22304A",
            "ink-shadow": "rgba(34,48,74,0.14)", "accent": "#C0392B", "accent-ink": "#A52F23",
        ]),
        dark: ThemePalette(colors: [
            "bg": "#171614", "bg-sidebar": "#1C1B19", "bg-card": "#232220", "bg-muted": "#2B2A27",
            "text": "#F0EEE8", "text-sec": "#B3AEA3", "ink": "rgba(240,238,232,0.26)",
            "ink-shadow": "rgba(0,0,0,0.42)", "accent": "#C0392B", "accent-ink": "#FF9B8C",
        ])
    )
}

@MainActor
public enum DesktopTypography {
    private static let baseFont: CTFont? = {
        guard let url = Bundle.main.url(forResource: "Nunito", withExtension: "ttf"),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first else { return nil }
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return CTFontCreateWithFontDescriptor(descriptor, 14, nil)
    }()

    public static var isBundled: Bool { baseFont != nil }

    public static func font(_ size: CGFloat, weight: Int = 400) -> Font {
        let size = size * DesktopReadability.factor
        guard let baseFont else {
            return .system(size: size, weight: weight >= 800 ? .heavy : weight >= 600 ? .semibold : .regular,
                           design: .rounded)
        }
        let wght = NSNumber(value: 0x77676874)
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [wght: NSNumber(value: weight)]
        ] as CFDictionary)
        return Font(CTFontCreateCopyWithAttributes(baseFont, size, nil, descriptor))
    }
}

public struct WidgetTheme: Codable, Sendable {
    public let name: String
    public let light: ThemePalette
    public let dark: ThemePalette
    public let appearance: AppearanceChoice

    public init(pack: ThemePack, appearance: AppearanceChoice) {
        name = pack.name
        light = pack.light
        dark = pack.dark
        self.appearance = appearance
    }

    public func style(for scheme: ColorScheme) -> ThemeStyle {
        let mode = appearance.resolve(scheme)
        return ThemeStyle(palette: mode == .dark ? dark : light, appearance: mode)
    }
}

public enum WidgetThemeBridge {
    public static let kind = "AWorthyThemeWidget"

    public static var isConfigured: Bool {
        Bundle.main.object(forInfoDictionaryKey: "AWorthyAppGroup") as? String != nil
    }

    private static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "AWorthyAppGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("theme.json", isDirectory: false)
    }

    @discardableResult
    public static func publish(_ theme: WidgetTheme) throws -> Bool {
        guard isConfigured else { return false }
        guard let file else { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(theme).write(to: file, options: .atomic)
        return true
    }

    public static func current() -> WidgetTheme {
        if let file, let bytes = try? Data(contentsOf: file),
           let theme = try? JSONDecoder().decode(WidgetTheme.self, from: bytes) {
            return theme
        }
        return WidgetTheme(pack: BuiltInTheme.pack, appearance: .system)
    }
}

/// Shares today's agenda with the Today widget through the App Group container.
/// Without a signed App Group build the widget shows set-up instructions instead.
public enum AgendaBridge {
    public static let kind = "AWorthyTodayWidget"
    /// The next-lesson widget reads the same agenda file.
    public static let nextLessonKind = "AWorthyNextLessonWidget"

    private static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "AWorthyAppGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("agenda.json", isDirectory: false)
    }

    @discardableResult
    public static func publish(_ snapshot: AgendaSnapshot) throws -> Bool {
        guard WidgetThemeBridge.isConfigured else { return false }
        guard let file else { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
        return true
    }

    public static func current() -> AgendaSnapshot? {
        guard let file, let bytes = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(AgendaSnapshot.self, from: bytes)
    }
}
