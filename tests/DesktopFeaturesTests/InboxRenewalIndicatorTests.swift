import Foundation
import DesktopCore
import SwiftUI
import Testing
@testable import DesktopFeatures

private typealias Indicator = InboxRenewalIndicator

private func sample(_ state: Indicator.State, reachable: Bool? = nil, lastSeen: Date? = nil,
                    busy: Bool = false) -> Indicator.Snapshot {
    .init(state: state, message: "Sample", expiry: nil, checked: nil,
          nextCheck: nil, reachable: reachable, lastSeen: lastSeen, busy: busy)
}

@Test func renewalIndicatorSeparatesLastContactFromReachability() {
    let seen = Date(timeIntervalSince1970: 1_700_000_000)
    #expect(sample(.healthy).connection == "Connection unknown")
    #expect(sample(.healthy, lastSeen: seen).connection.hasPrefix("Last seen "))
    #expect(sample(.healthy, reachable: true, lastSeen: seen).connection.hasPrefix("Reached "))
    #expect(sample(.waiting, reachable: false, lastSeen: seen).connection.hasPrefix("Unavailable · Last seen "))
    #expect(sample(.paused, reachable: true).connection == "Connection checks paused")
}

@MainActor
@Test func renewalIndicatorOnlyChecksWhenEnabledAndIdle() {
    let indicator = Indicator()
    var checks = 0, probes = 0, openings = 0
    indicator.configure(bell: URL.currentDirectory().appending(path: "absent-test-artwork.png"),
                        probe: { probes += 1 }, check: { checks += 1 }, openCompanion: { openings += 1 })
    for info in [nil, sample(.paused), sample(.healthy, busy: true)] {
        indicator.snapshot = info
        indicator.opened()
        indicator.checkNow()
    }
    #expect(checks == 0)
    #expect(probes == 0)
    indicator.openCompanion()
    #expect(openings == 1)
    indicator.snapshot = sample(.attention)
    #expect(probes == 0)
    indicator.opened()
    #expect(probes == 1)
    #expect(checks == 0)
    indicator.checkNow()
    #expect(checks == 1)
}

@MainActor
@Test func renewalIndicatorUsesFixedToolbarFootprint() throws {
    let indicator = Indicator()
    let states: [Indicator.State] = [.healthy, .paused, .unknown, .waiting, .attention]
    #expect(Set(states.map { $0.badge.symbol }).count == states.count)
    for state in states {
        indicator.snapshot = sample(state)
        for dark in [false, true] {
            let image = ImageRenderer(content: InboxRenewalButton(indicator: indicator, palette: .standard(dark: dark)))
            let bitmap = try #require(image.cgImage)
            #expect(bitmap.width == Int(TopBarLayout.buttonSide))
            #expect(bitmap.height == Int(TopBarLayout.buttonSide))
        }
    }
}
