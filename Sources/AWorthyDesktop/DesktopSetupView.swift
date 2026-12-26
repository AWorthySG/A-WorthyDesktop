import AppKit
import DesktopCore
import DesktopFeatures
import DesktopPresentation
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

/// One page that turns on the dock, top bar, lessons and desktop pictures together.
struct DesktopSetupView: View {
    @ObservedObject var model: DesktopModel
    /// Observed so a switch changed on another page shows here.
    @ObservedObject var controller: DesktopFeaturesController
    let design: ThemeStyle

    @ViewState private var setup = DesktopSetup()
    @ViewState private var confirming = false

    private var state: DesktopSetup.State { model.setupState }
    private var changes: [DesktopSetup.Feature] { setup.changes(from: state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 16) {
                    CardTitle(title: "Set up my desktop", symbol: "checklist", design: design, mascot: "mascot-home")
                    caption("Select the desktop features you want to turn on. Your existing settings and iPhone renewal stay in place.")
                    ForEach(DesktopSetup.Feature.allCases) { feature in row(feature) }
                    HStack(spacing: 12) {
                        Button("Set up my desktop") { confirming = true }
                            .buttonStyle(StickerButton(design: design, primary: true))
                            .disabled(model.isDemo || changes.isEmpty)
                        if changes.isEmpty { caption("Nothing left to turn on.") }
                    }
                    if let message = controller.lastError {
                        Text(message)
                            .font(DesktopTypography.font(12, weight: 700))
                            .foregroundStyle(design.color("accent-ink"))
                    }
                }
            }
            DesktopMonitorCard(design: design, isDemo: model.isDemo, features: controller,
                               renewal: model.inboxRenewal.indicator)
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 12) {
                    DesktopWallpapersView(model: model, design: design, choosingOnly: !model.desktopWallpapers.enabled)
                    if model.desktopWallpapers.enabled && !model.desktopActionsUnlocked {
                        caption("Enable desktop controls on Desktop surfaces to change or restore these pictures.")
                        Button("Open Desktop surfaces") { model.page = .surfaces }
                            .buttonStyle(StickerButton(design: design))
                    }
                }
            }
            StickerCard(design: design) { thisCopy }
        }
        .confirmationDialog("Set up my desktop?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Turn on") { model.setUpDesktop(setup) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmation)
        }
    }

    private var confirmation: String {
        var lines = ["This turns on: " + changes.map(\.title).joined(separator: ", ") + "."]
        if changes.contains(.dock) { lines.append("The macOS Dock restarts and waits behind the A-Worthy dock.") }
        if changes.contains(.lessons) { lines.append("macOS may ask for Calendar, Reminders and notification access.") }
        if changes.contains(.wallpapers) { lines.append("Each desktop’s earlier picture is saved before it changes.") }
        return lines.joined(separator: "\n")
    }

    private func row(_ feature: DesktopSetup.Feature) -> some View {
        let isOn = state.on.contains(feature)
        let blocker = DesktopSetup.blocker(for: feature, in: state)
        return HStack(alignment: .top, spacing: 12) {
            Button {
                if setup.selected.contains(feature) { setup.selected.remove(feature) }
                else { setup.selected.insert(feature) }
            } label: {
                Image(systemName: isOn || (blocker == nil && setup.selected.contains(feature)) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(design.color(isOn ? "text-sec" : "accent-ink"))
            }
            .buttonStyle(.plain)
            .disabled(isOn || blocker != nil)
            .accessibilityLabel(feature.title)
            .accessibilityValue(isOn ? "On" : setup.selected.contains(feature) ? "Ticked" : "Not ticked")
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title).font(DesktopTypography.font(14, weight: 850))
                caption(explanation(feature))
                if let blocker {
                    Text(reason(blocker))
                        .font(DesktopTypography.font(12, weight: 700))
                        .foregroundStyle(design.color("accent-ink"))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if isOn {
                Text("On")
                    .font(DesktopTypography.font(12, weight: 800))
                    .foregroundStyle(design.color("text-sec"))
                    .accessibilityHidden(true)
            }
        }
    }

    private func explanation(_ feature: DesktopSetup.Feature) -> String {
        switch feature {
        case .dock: "Shows your Dock apps along the bottom in the A-Worthy style."
        case .topBar: "Adds a strip below the macOS menu bar with the launcher, Wi-Fi, battery and clock."
        case .lessons: "Shows your next lesson and today’s reminders, and notifies you 5 minutes before a lesson."
        case .wallpapers: "Changes the picture when you open desktop 1, 2 or 3."
        }
    }

    private func reason(_ blocker: DesktopSetup.Blocker) -> String {
        switch blocker {
        case .noPictureChosen: "Choose at least one picture below first."
        case .themedWallpaperApplied: "Restore the themed wallpaper first. It covers every desktop."
        }
    }

    private var thisCopy: some View {
        VStack(alignment: .leading, spacing: 9) {
            CardTitle(title: "This copy of the app", symbol: "info.circle", design: design, mascot: "mascot-resource_library")
            Text(model.version?.detail ?? "Development build")
                .font(DesktopTypography.font(14, weight: 700))
                .textSelection(.enabled)
            caption(Bundle.main.bundleURL.path)
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    .buttonStyle(StickerButton(design: design))
                    .disabled(model.isDemo)
                if model.inboxRenewal.isConfigured {
                    Button("Manage iPhone renewal") { model.page = .companion }
                        .buttonStyle(StickerButton(design: design))
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(DesktopTypography.font(13))
            .foregroundStyle(design.color("text-sec"))
            .fixedSize(horizontal: false, vertical: true)
    }
}
