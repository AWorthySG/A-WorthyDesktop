import AppKit
import DesktopFeatures
import DesktopIntegrations
import DesktopPresentation
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct GuidedSettingsView: View {
    @ObservedObject var model: DesktopModel
    let design: ThemeStyle
    var restoring = false

    @ViewState private var setting = GuidedSetting.dockPosition
    @ViewState private var observed = ""
    @ViewState private var desired = ""

    private var available: [GuidedSetting] {
        restoring ? model.guidedRecords.filter { $0.stage != .restored }.map(\.setting) : GuidedSetting.allCases
    }

    private var selection: GuidedSetting { available.contains(setting) ? setting : available.first ?? .dockPosition }
    private var record: GuidedSettingRecord? { model.guidedRecords.first { $0.setting == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: restoring ? "Guided restore" : "Dock and menu bar", symbol: "slider.horizontal.3", design: design)
            Text(restoring ? "Set the saved value in System Settings, then confirm what you see." :
                 "Check the existing value in System Settings. Save it here before making a guided change.")
                .font(DesktopTypography.font(13))
                .foregroundStyle(design.color("text-sec"))
            Picker("Setting", selection: Binding(get: { selection }, set: {
                setting = $0
                observed = ""
                desired = ""
            })) {
                ForEach(available) { value in Text(value.title).tag(value) }
            }
            .fixedSize(horizontal: true, vertical: false)
            HStack {
                Text(selection.settingsPath)
                    .font(DesktopTypography.font(12, weight: 700))
                    .foregroundStyle(design.color("text-sec"))
                Spacer()
                Button("Open System Settings", systemImage: "arrow.up.right", action: model.openSettings)
                    .buttonStyle(StickerButton(design: design))
            }
            if let record, record.stage != .restored {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow {
                        Text("Saved original")
                        Text(record.original).font(DesktopTypography.font(14, weight: 850))
                    }
                    GridRow {
                        Text("Proposed value")
                        Text(record.proposed).font(DesktopTypography.font(14, weight: 850))
                    }
                }
            }
            HStack(alignment: .center, spacing: 12) {
                Picker("Observed value", selection: $observed) {
                    Text("Select value").tag("")
                    ForEach(selection.choices, id: \.self) { Text($0).tag($0) }
                }
                .fixedSize(horizontal: true, vertical: false)
                if restoring {
                    Button("Confirm restored") { model.verifyGuided(selection, observed: observed, restore: true) }
                        .buttonStyle(StickerButton(design: design, primary: true))
                        .disabled(observed.isEmpty || model.isDemo)
                } else if let record, record.stage != .restored {
                    Button("Confirm applied") { model.verifyGuided(selection, observed: observed, restore: false) }
                        .buttonStyle(StickerButton(design: design, primary: true))
                        .disabled(observed.isEmpty || model.isDemo)
                } else {
                    Picker("Proposed value", selection: Binding(get: { desired.isEmpty ? selection.suggestedValue : desired },
                                                               set: { desired = $0 })) {
                        ForEach(selection.choices, id: \.self) { Text($0).tag($0) }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    Button("Save baseline") {
                        model.saveGuided(selection, observed: observed,
                                         desired: desired.isEmpty ? selection.suggestedValue : desired)
                    }
                    .buttonStyle(StickerButton(design: design, primary: true))
                    .disabled(observed.isEmpty || !model.desktopActionsUnlocked || model.isDemo)
                }
            }
        }
    }
}

struct CompanionPage: View {
    @ObservedObject var controller: DesktopFeaturesController
    let design: ThemeStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 15) {
                    CardTitle(title: "Baby A-Worthling", symbol: "sparkles", design: design)
                    Text("Choose a corner for the companion. It stays still when idle and follows macOS Reduce Motion.")
                        .font(DesktopTypography.font(14))
                        .foregroundStyle(design.color("text-sec"))
                    Toggle("Show desktop companion", isOn: Binding(get: { controller.mascotVisible },
                                                                  set: controller.setMascotVisible))
                        .disabled(!controller.mascotAvailable)
                    if !controller.mascotAvailable {
                        Text("This bundle needs the private Baby A-Worthling sprite.")
                            .font(DesktopTypography.font(12, weight: 700))
                            .foregroundStyle(design.color("text-sec"))
                    }
                    Picker("Position", selection: Binding(get: { controller.mascotCorner }, set: controller.setMascotCorner)) {
                        ForEach(MascotCorner.allCases) { corner in Text(corner.label).tag(corner) }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!controller.mascotVisible)
                    HStack {
                        Button("Play animation", systemImage: "play.fill", action: controller.playMascotAnimation)
                            .buttonStyle(StickerButton(design: design, primary: true))
                        Button("Pause", systemImage: "pause.fill", action: controller.pauseMascotAnimation)
                            .buttonStyle(StickerButton(design: design))
                    }
                    .disabled(!controller.mascotVisible)
                }
            }
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 11) {
                    CardTitle(title: "Menu bar", symbol: "menubar.rectangle", design: design)
                    Text("Open the A-Worthy manager and launcher from a menu bar item.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                    Toggle("Show A-Worthy in the menu bar", isOn: Binding(get: { controller.menuBarVisible },
                                                                         set: controller.setMenuBarVisible))
                }
            }
            if let message = controller.lastError {
                Text(message).foregroundStyle(design.color("accent-ink"))
            }
        }
    }
}
