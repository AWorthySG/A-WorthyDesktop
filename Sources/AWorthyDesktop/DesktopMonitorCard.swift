import DesktopFeatures
import DesktopPresentation
import SwiftUI

/// Reads the monitor's local summary only while the card is in view.
struct DesktopMonitorCard: View {
    let design: ThemeStyle
    let isDemo: Bool
    @ObservedObject var features: DesktopFeaturesController
    @ObservedObject var renewal: InboxRenewalIndicator
    @State private var stopWhenComplete = DesktopHealthMonitor.stopWhenComplete
    @State private var autoRepair = DesktopHealthMonitor.automaticRecovery
    @State private var attempted = false
    @State private var visible = false
    @State private var enabled: Bool?
    @State private var summary: DesktopHealthReport?
    @State private var confirmingReset = false

    private static let desktops = ["Teaching", "Development", "Administration"]
    private static let headings = ["Assigned", "Launcher", "Dock up", "Dock hid", "Full screen"]

    var body: some View {
        StickerCard(design: design) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardTitle(title: "Desktop monitor", symbol: "display", design: design,
                              mascot: "mascot-topic_checklist")
                    Spacer()
                    if isDemo {
                        Text("Preview")
                    } else if let enabled {
                        Button(enabled ? "Pause" : (summary?.complete == true ? "Run again" : "Resume"), systemImage: enabled ? "pause" : "play.fill") {
                            if !enabled && summary?.complete == true { DesktopHealthMonitor.reset() }
                            DesktopHealthMonitor.setEnabled(!enabled)
                            refresh()
                        }
                        .buttonStyle(StickerButton(design: design))
                        .accessibilityHint("Only changes background checks. Your desktop settings stay the same.")
                    }
                }
                Text("Checks run as you work. A-Worthy leaves your pointer, windows and desktops in place.")
                    .fixedSize(horizontal: false, vertical: true)
                if !isDemo {
                    Toggle("Repair missing bars quietly while checks run", isOn: $autoRepair)
                        .onChange(of: autoRepair) { DesktopHealthMonitor.automaticRecovery = autoRepair }
                    if let count = summary?.repairAttempts { Text("Quiet repair attempts · \(count)") }
                    Toggle("Stop checking after all three desktops pass", isOn: $stopWhenComplete)
                        .onChange(of: stopWhenComplete) { DesktopHealthMonitor.stopWhenComplete = stopWhenComplete }
                    if !features.topBarVisible || !features.dockVisible || !features.dockAutoHide {
                        Text("The full checklist needs both bars enabled and the Dock set to auto-hide. Disabled features stay pending.")
                    }
                }
                table
                HStack(spacing: 16) {
                    legend(true)
                    legend(nil)
                    legend(false)
                }
                Text("Assigned means macOS lists both bars on that desktop. The other checks show whether the launcher appeared, the Dock rose and hid, and both bars disappeared in full screen.")
                    .fixedSize(horizontal: false, vertical: true)
                if let details {
                    Text(details)
                        .font(DesktopTypography.font(13, weight: 750))
                        .foregroundStyle(design.color("text"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(summary?.advice ?? [], id: \.self) { line in
                    Label(line, systemImage: "exclamationmark.triangle").foregroundStyle(design.color("accent-ink"))
                }
                if !isDemo, let warning = renewal.snapshot?.quietWarning {
                    Label(warning, systemImage: "iphone").foregroundStyle(design.color("accent-ink"))
                }
                if !isDemo {
                    HStack {
                        Button("Repair bars", systemImage: "wrench.and.screwdriver") {
                            features.repairPanels()
                            attempted = true
                        }
                        .buttonStyle(StickerButton(design: design))
                        .disabled(!features.topBarVisible && !features.dockVisible)
                        Text(attempted ? "Rechecked the enabled bars. The Dock still follows your auto-hide setting."
                                       : "Reattach the enabled bars without restarting macOS Dock.")
                    }
                }
                footer
            }
            .font(DesktopTypography.font(13, weight: 600))
            .foregroundStyle(design.color("text-sec"))
        }
        .onScrollVisibilityChange(threshold: 0.05) { visible = $0 }
        .task(id: visible && !isDemo) {
            guard visible, !isDemo else { return }
            repeat {
                refresh()
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
            } while !Task.isCancelled
        }
    }

    private var table: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 10) {
            GridRow {
                Text("Desktop").gridColumnAlignment(.leading)
                ForEach(Self.headings, id: \.self) { heading in
                    Text(heading).frame(maxWidth: .infinity)
                }
            }
            .font(DesktopTypography.font(12, weight: 800))
            .multilineTextAlignment(.center)
            .accessibilityHidden(true)
            ForEach(Self.desktops.indices, id: \.self) { index in
                let number = index + 1
                let row = summary?.rows.first { $0.number == number }
                let results: [Bool?] = [
                    row?.attached, row?.launcher, row?.dockRevealed == true ? true : nil,
                    row?.dockHidden == true ? true : nil, row?.fullScreen
                ]
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    HStack(spacing: 7) {
                        Text("\(number)")
                            .frame(width: 23, height: 23)
                            .background([Color.mint, .cyan, .orange][index].opacity(0.22).gradient, in: Circle())
                        Text(Self.desktops[index])
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .font(DesktopTypography.font(13, weight: 800))
                    .foregroundStyle(design.color("text"))
                    .help(row?.lastSeen.map { "Last seen " + $0.formatted(date: .abbreviated, time: .shortened) }
                          ?? "Waiting for this desktop")
                    ForEach(Self.headings.indices, id: \.self) { column in
                        mark(results[column])
                            .accessibilityLabel("\(Self.desktops[index]), \(Self.headings[column]), \(resultText(results[column]))")
                    }
                }
            }
        }
        .padding(12)
        .background(design.color("bg-muted"), in: RoundedRectangle(cornerRadius: 12))
    }

    private var details: String? {
        guard let summary else { return nil }
        var parts: [String] = []
        if let cpu = summary.cpuPercent {
            parts.append(cpu.formatted(.number.precision(.fractionLength(1))) + "% CPU")
        }
        if let memory = summary.memoryMB { parts.append("\(memory) MB") }
        if !parts.isEmpty { parts.insert("A-Worthy Desktop", at: 0) }
        if let renewal = summary.renewalEnabled {
            parts.append(renewal ? "Inbox renewal configured" : "Inbox renewal paused")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    private var footer: some View {
        HStack {
            if enabled == false {
                Text(summary?.complete == true ? "All checks passed · monitoring stopped" : "Checks paused")
            } else if let date = summary?.updated {
                Text("Updated " + date.formatted(date: .abbreviated, time: .shortened))
            } else if !isDemo {
                Text("Waiting for the first check")
            }
            Spacer()
            if confirmingReset {
                Button("Cancel") { confirmingReset = false }
                Button("Clear results", role: .destructive) {
                    DesktopHealthMonitor.reset()
                    confirmingReset = false
                    refresh()
                }
            } else if summary != nil && !isDemo {
                Button("Reset results") { confirmingReset = true }
                    .help("Clear the saved checks for all three desktops")
            }
        }
        .buttonStyle(StickerButton(design: design))
    }

    private func refresh() {
        guard !isDemo else { return }
        enabled = DesktopHealthMonitor.isEnabled
        summary = DesktopHealthMonitor.report()
    }

    private func resultText(_ result: Bool?) -> String {
        switch result {
        case true: "Passed"
        case false: "Needs attention"
        case nil: "Waiting"
        }
    }

    private func legend(_ result: Bool?) -> some View {
        HStack(spacing: 5) {
            mark(result).accessibilityHidden(true)
            Text(resultText(result))
        }
    }

    @ViewBuilder
    private func mark(_ result: Bool?) -> some View {
        switch result {
        case true:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(design.appearance == .dark ? Color.mint : Color(red: 0.08, green: 0.45, blue: 0.33))
        case false:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(design.color("accent-ink"))
        case nil:
            Image(systemName: "minus").foregroundStyle(design.color("text-sec"))
        }
    }
}
