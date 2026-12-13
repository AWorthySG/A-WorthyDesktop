import Foundation
import SwiftUI

/// A-Worthy SubjectChip tokens anchor the gradients in both appearances.
struct ClaudeOutputTint: Hashable {
    struct RGB: Hashable {
        let red, green, blue: Double

        init(_ hex: UInt32) {
            red = Double(hex >> 16) / 255
            green = Double((hex >> 8) & 255) / 255
            blue = Double(hex & 255) / 255
        }

        private init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        func mixed(with other: RGB, amount: Double) -> RGB {
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * amount }
            return RGB(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue))
        }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
    }

    let paper, ink, accent: RGB

    private init(_ paper: UInt32, _ ink: UInt32, _ accent: UInt32) {
        self.paper = RGB(paper)
        self.ink = RGB(ink)
        self.accent = RGB(accent)
    }

    struct RowStyle {
        let start, end, label, folder: RGB
    }

    func rowStyle(dark: Bool) -> RowStyle {
        if dark {
            // Carry the pastels in the lettering against a softly tinted surface.
            let base = RGB(0x26252B)
            return RowStyle(start: base.mixed(with: accent, amount: 0.26),
                            end: base.mixed(with: accent, amount: 0.055),
                            label: paper.mixed(with: accent, amount: 0.15),
                            folder: paper.mixed(with: accent, amount: 0.32))
        }
        // Fade towards warm ivory, keeping the strongest colour by the icon.
        return RowStyle(start: paper.mixed(with: accent, amount: 0.065),
                        end: paper.mixed(with: RGB(0xFFFCF8), amount: 0.72),
                        label: ink.mixed(with: RGB(0x24283B), amount: 0.16),
                        folder: accent.mixed(with: ink, amount: 0.22))
    }

    private static let stone = Self(0xF1EDE3, 0x5E594F, 0xC9C1AF)
    private static let subjects: [String: Self] = [
        "english 1184": .init(0xE6F1FB, 0x1B5F92, 0x2C82C4),
        "elementary mathematics": .init(0xDFF3F0, 0x0D6E63, 0x12907F),
        "additional mathematics": .init(0xFDEEE0, 0xA8500E, 0xD2691E),
        "general paper": .init(0xE5F5E9, 0x1F7A3D, 0x3DAA5C),
        "h1 economics": .init(0xF6E9F2, 0x8A3A6B, 0xAD4A87),
        "h2 economics": .init(0xFFF0EE, 0x962D22, 0xC0392B),
        "chemistry": .init(0xFDE8EE, 0xB32048, 0xE0577E),
        "biology": .init(0xE5F5DB, 0x336315, 0x56A923),
        "ib myp": .init(0xF0F3DF, 0x52690F, 0x6E8B1E),
        "social studies": .init(0xFAF0D6, 0x7C5A0B, 0xC2910D),
        "ib language and literature": .init(0xF5EBF7, 0x6A3678, 0x9B52AD),
        // Mixed subjects and administrative folders in Claude Outputs.
        "a-level economics": .init(0xF7E5F2, 0x7F315F, 0xAE4483),
        "ib": .init(0xEFF4D2, 0x53670D, 0x768E24),
        "business and admin": .init(0xFDF3DE, 0x815904, 0xDC9C0D),
        "marked scripts": .init(0xECEBFF, 0x4E408D, 0x7664CD),
        "o-level sciences": .init(0xDAF4FA, 0x145F76, 0x209EBA),
        "other": .init(0xE9EEF4, 0x445467, 0x7087A1),
        "unsorted": stone
    ]

    static func subject(_ title: String) -> Self {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let known = subjects[key] { return known }
        // Swift's hashValue changes on relaunch. Keep new folder colours stable.
        let seed = key.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        return hue(Double(seed) / 4294967296)
    }

    static func day(_ date: Date?) -> Self {
        guard let date else { return stone }
        let calendar = ClaudeOutputGroups.calendar
        let midnight = calendar.startOfDay(for: date)
        guard let ordinal = calendar.ordinality(of: .day, in: .era, for: midnight) else { return stone }
        // A golden-angle step separates consecutive days and weekly lessons
        // without tying the colour to the row's position or the current search.
        let turns = Double(ordinal) * 0.38196601125
        return hue(turns - floor(turns))
    }

    private static func hue(_ turns: Double) -> Self {
        // The same hue in a pastel wash, dark ink and a saturated detail.
        func rgb(saturation: Double, value: Double) -> UInt32 {
            func channel(_ offset: Double) -> UInt32 {
                let k = (offset + turns * 6).truncatingRemainder(dividingBy: 6)
                let amount = max(0, min(k, 4 - k, 1))
                return UInt32((255 * value * (1 - saturation * amount)).rounded())
            }
            return channel(5) << 16 | channel(3) << 8 | channel(1)
        }
        return Self(rgb(saturation: 0.105, value: 0.985), rgb(saturation: 0.77, value: 0.39),
                    rgb(saturation: 0.72, value: 0.68))
    }
}
