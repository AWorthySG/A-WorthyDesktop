import AppKit
import DesktopCore
import SwiftUI

/// The launcher observes renewal state from the app. It never reads pairing records
/// or contacts a phone when the bar is drawn, resized or moved between Spaces.
@MainActor
public final class InboxRenewalIndicator: ObservableObject {
    public enum State: Equatable {
        case healthy, paused, waiting, attention, unknown

        var label: String {
            switch self {
            case .healthy: "Renewal on track"
            case .paused: "Auto-renew paused"
            case .waiting: "Waiting to retry"
            case .attention: "Needs attention"
            case .unknown: "Awaiting a check"
            }
        }

        var badge: (color: Color, symbol: String) {
            switch self {
            case .healthy: (StickerPalette.mint, "checkmark")
            case .paused: (StickerPalette.mist, "pause.fill")
            case .waiting: (StickerPalette.gold, "clock")
            case .attention: (StickerPalette.coral, "exclamationmark")
            case .unknown: (StickerPalette.lavender, "questionmark")
            }
        }
    }

    public struct Snapshot: Equatable {
        let state: State
        let message: String
        let expiry, checked, nextCheck: Date?
        let reachable: Bool?
        let lastSeen: Date?
        let busy: Bool

        public init(state: State, message: String, expiry: Date?, checked: Date?, nextCheck: Date?,
                    reachable: Bool?, lastSeen: Date?, busy: Bool) {
            self.state = state
            self.message = message
            self.expiry = expiry
            self.checked = checked
            self.nextCheck = nextCheck
            self.reachable = reachable
            self.lastSeen = lastSeen
            self.busy = busy
        }

        var title: String { busy ? "Checking Inbox…" : state.label }
        var canCheck: Bool { state != .paused && !busy }
        var connection: String {
            if state == .paused { return "Connection checks paused" }
            let seen = lastSeen.map { $0.formatted(date: .abbreviated, time: .shortened) }
            switch reachable {
            case true: return seen.map { "Reached \($0)" } ?? "Reachable at last check"
            case false: return seen.map { "Unavailable · Last seen \($0)" } ?? "Unavailable at last check"
            case nil: return seen.map { "Last seen \($0)" } ?? "Connection unknown"
            }
        }
    }

    @Published public var snapshot: Snapshot?
    @Published private(set) var bell: NSImage?
    private var probe: () -> Void = {}
    private var check: () -> Void = {}
    private(set) var openCompanion: () -> Void = {}

    public init() {}

    public func configure(bell: URL, probe: @escaping () -> Void, check: @escaping () -> Void,
                          openCompanion: @escaping () -> Void) {
        self.probe = probe
        self.check = check
        self.openCompanion = openCompanion
        Task { [weak self] in
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: bell) }.value
            self?.bell = data.flatMap(NSImage.init(data:))
        }
    }

    func opened() { if snapshot?.canCheck == true { probe() } }
    func checkNow() { if snapshot?.canCheck == true { check() } }
}

@MainActor
struct InboxRenewalButton: View {
    @ObservedObject var indicator: InboxRenewalIndicator
    let palette: DesktopFeaturesPalette
    @State private var showing = false
    private let side = TopBarLayout.buttonSide

    var body: some View {
        if let info = indicator.snapshot {
            let hint = "A-Worthy Inbox · iPhone Air\n\(info.title)\n\(info.connection)"
            Button { showing.toggle() } label: {
                let frame = RoundedRectangle(cornerRadius: 13, style: .continuous)
                let badge = info.busy ? (color: StickerPalette.lens, symbol: "arrow.triangle.2.circlepath") : info.state.badge
                Group {
                    if let bell = indicator.bell {
                        Image(nsImage: bell).resizable().interpolation(.high).scaledToFit()
                    } else {
                        AWorthyIcon(kind: .inbox, dark: palette.dark)
                    }
                }
                .frame(width: side - 8, height: side - 8)
                .frame(width: side, height: side)
                .background {
                    frame.fill(palette.shadow).offset(x: 1.5, y: 2)
                    frame.fill(Color(nsColor: palette.surface))
                    frame.fill(LinearGradient(colors: [badge.color.opacity(0.32), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    frame.strokeBorder(palette.outline.opacity(0.85), lineWidth: 1.5)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(StickerPalette.ink)
                        .frame(width: 18, height: 18)
                        .background(badge.color, in: Circle())
                        .overlay(Circle().strokeBorder(StickerPalette.ink, lineWidth: 1.4))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hint)
            .accessibilityLabel("A-Worthy Inbox on iPhone Air")
            .accessibilityValue("\(info.title). \(info.connection)")
            .accessibilityHint("Show renewal details")
            .popover(isPresented: $showing) {
                details.task { indicator.opened() }
            }
        }
    }

    @ViewBuilder private var details: some View {
        if let info = indicator.snapshot {
            VStack(alignment: .leading, spacing: 11) {
                Text("A-Worthy Inbox · iPhone Air").font(TopBarTypography.font(18, weight: 900))
                Label(info.title, systemImage: info.busy ? "arrow.triangle.2.circlepath" : info.state.badge.symbol)
                    .font(TopBarTypography.font(15, weight: 850))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(info.state.badge.color.opacity(0.25), in: Capsule())
                Label(info.connection, systemImage: "iphone")
                if !info.busy, !info.message.isEmpty {
                    Text(info.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let checked = info.checked { dateRow("Last check", checked) }
                if info.canCheck, let next = info.nextCheck {
                    dateRow(info.state == .waiting ? "Next retry" : "Next check", next)
                }
                if let expiry = info.expiry { dateRow("Expires", expiry) }
                Divider()
                HStack {
                    Button("Companion") {
                        showing = false
                        indicator.openCompanion()
                    }
                    Spacer()
                    Button("Check now") { indicator.checkNow() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!info.canCheck)
                }
            }
            .font(TopBarTypography.font(14, weight: 750))
            .frame(width: 310, alignment: .leading)
            .padding(16)
            .colorScheme(palette.dark ? .dark : .light)
        }
    }

    private func dateRow(_ name: String, _ date: Date) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(date.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
