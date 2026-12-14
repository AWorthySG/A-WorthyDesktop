import DesktopCore
import Foundation
import Testing

@Test func calculatorHandlesSpotlightStyleArithmetic() throws {
    #expect(SpotlightCalculator.evaluate("2+3*4") == 14)
    #expect(SpotlightCalculator.evaluate("(2+3)*4") == 20)
    #expect(SpotlightCalculator.evaluate("2^3^2") == 512)          // right-associative
    #expect(SpotlightCalculator.evaluate("-2^2") == -4)
    #expect(SpotlightCalculator.evaluate("10 % 3") == 1)
    #expect(SpotlightCalculator.evaluate("12×3÷4") == 9)
    #expect(SpotlightCalculator.evaluate("2(3+4)") == 14)
    #expect(SpotlightCalculator.evaluate("1,250*2") == 2500)
    #expect(SpotlightCalculator.evaluate("sqrt(16)+log(100)") == 6)
    let twoPi = try #require(SpotlightCalculator.evaluate("2pi"))
    #expect(abs(twoPi - 2 * .pi) < 1e-12)
    let sine = try #require(SpotlightCalculator.evaluate("sin(pi/2)"))
    #expect(abs(sine - 1) < 1e-12)
}

@Test func calculatorIgnoresTextThatIsNotMath() {
    #expect(SpotlightCalculator.evaluate("42") == nil)              // a plain number is a search, not a sum
    #expect(SpotlightCalculator.evaluate("Safari") == nil)
    #expect(SpotlightCalculator.evaluate("A-Math") == nil)
    #expect(SpotlightCalculator.evaluate("2+") == nil)
    #expect(SpotlightCalculator.evaluate("(2+3") == nil)
    #expect(SpotlightCalculator.evaluate("1/0") == nil)             // not finite
    #expect(SpotlightCalculator.evaluate("foo(2)") == nil)
    #expect(SpotlightCalculator.evaluate(String(repeating: "1+", count: 150) + "1") == nil)
}

@Test func calculatorResultsReadLikeSpotlight() {
    let locale = Locale(identifier: "en_SG")
    #expect(SpotlightCalculator.format(14, locale: locale) == "14")
    #expect(SpotlightCalculator.format(0.1 + 0.2, locale: locale) == "0.3")
    #expect(SpotlightCalculator.format(1_234_567.5, locale: locale) == "1,234,567.5")
    #expect(SpotlightCalculator.format(1e20, locale: locale).contains("E"))
}

@Test func resultsAreGroupedLikeSpotlight() {
    #expect(SpotlightCategory.from(contentTypes: ["com.apple.application-bundle", "com.apple.package"]) == .applications)
    #expect(SpotlightCategory.from(contentTypes: ["public.folder", "public.directory"]) == .folders)
    #expect(SpotlightCategory.from(contentTypes: ["com.apple.package", "public.folder"]) == .other)
    #expect(SpotlightCategory.from(contentTypes: ["com.adobe.pdf", "public.composite-content", "public.data"]) == .pdfs)
    #expect(SpotlightCategory.from(contentTypes: ["public.png", "public.image", "public.data"]) == .images)
    #expect(SpotlightCategory.from(contentTypes: ["org.openxmlformats.wordprocessingml.document", "public.composite-content"])
            == .documents)
    #expect(SpotlightCategory.from(contentTypes: ["com.apple.systempreference.prefpane"]) == .systemSettings)
    #expect(SpotlightCategory.applications < .folders && .folders < .documents)
}

@Test func topHitPrefersExactThenPrefixThenWordThenContents() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func score(_ name: String, app: Bool = false, daysAgo: Double? = nil) -> Double {
        SpotlightRanking.score(name: name, query: "math", lastUsed: daysAgo.map { now - $0 * 86_400 },
                               isApplication: app, now: now)
    }
    #expect(score("Math.pdf") > score("Mathematics.pdf"))                 // exact beats prefix
    #expect(score("Mathematics.pdf") > score("E Math notes.pdf"))         // prefix beats word
    #expect(score("E Math notes.pdf") > score("Aftermath.pdf"))           // word beats contains
    #expect(score("Aftermath.pdf") > score("Notes.pdf"))                  // name beats contents only
    #expect(score("Mathematics.pdf", daysAgo: 1) > score("Mathematica.pdf", daysAgo: 300))
    #expect(score("Notes.pdf", daysAgo: 0) < score("Aftermath.pdf", daysAgo: nil))   // recency never jumps a band
    #expect(score("Mathway", app: true) > score("Mathematics.pdf"))
    #expect(SpotlightRanking.score(name: "x", query: "  ", lastUsed: nil, isApplication: false) == 0)
}

@Test func webSearchAndAddresses() {
    #expect(SpotlightWeb.searchURL(for: "o level a math 2025")?.absoluteString
            == "https://www.google.com/search?q=o%20level%20a%20math%202025")
    #expect(SpotlightWeb.searchURL(for: "  ") == nil)
    #expect(SpotlightWeb.address(in: "lms.example.com")?.absoluteString == "https://lms.example.com")
    #expect(SpotlightWeb.address(in: "3.14*2") == nil)
    #expect(SpotlightWeb.address(in: "notes.pdf now") == nil)
    #expect(SpotlightWeb.address(in: "Safari") == nil)
}

@Test func launcherOpensCentredNearTheTop() {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
    let frame = LauncherPlacement.frame(in: screen, size: CGSize(width: 720, height: 222))
    #expect(frame.midX == screen.midX)
    #expect(frame.maxY < screen.maxY && frame.maxY > screen.maxY - 200)
    let tiny = LauncherPlacement.frame(in: CGRect(x: 100, y: 50, width: 500, height: 300), size: CGSize(width: 720, height: 500))
    #expect(tiny.width == 468 && tiny.minY == 50)
}

@Test func topBarClockShowsDayDateAndTime() {
    let locale = Locale(identifier: "en_SG")
    let zone = TimeZone(identifier: "Asia/Singapore")!
    let date = Date(timeIntervalSince1970: 1_796_200_500)   // Wed 2 Dec 2026, 4:35 pm in Singapore
    let full = TopBarClock.text(for: date, compact: false, locale: locale, timeZone: zone)
    #expect(full.contains("Wed") && full.contains("2") && full.contains("Dec") && full.contains("4:35"))
    let stacked = TopBarClock.text(for: date, compact: false, stacked: true, locale: locale, timeZone: zone)
    #expect(stacked.components(separatedBy: "\n").count == 2)
    #expect(stacked.replacingOccurrences(of: "\n", with: "  ") == full)
    let compact = TopBarClock.text(for: date, compact: true, locale: locale, timeZone: zone)
    #expect(compact.contains("Wed") && compact.contains("4:35") && !compact.contains("Dec"))
    #expect(TopBarClock.spokenText(for: date, locale: locale, timeZone: zone).contains("Wednesday"))
    print(full, "|", compact)
}
