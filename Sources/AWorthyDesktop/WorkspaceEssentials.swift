import DesktopCore
import DesktopFeatures
import DesktopPresentation
import SwiftUI

struct WorkspaceEssentials: View {
    let controller: DesktopFeaturesController
    let design: ThemeStyle
    @State private var percent = Double((DesktopReadability.factor * 100).rounded())
    @State private var snap = DesktopSnapping.enabled

    var body: some View {
        StickerCard(design: design) {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "Reading size", symbol: "textformat.size", design: design, mascot: "mascot-classes_groups")
                HStack(spacing: 14) {
                    Text("Aa").font(DesktopTypography.font(17, weight: 900))
                    Slider(value: $percent, in: 100...120, step: 5, onEditingChanged: { editing in
                        if !editing { apply() }
                    }).accessibilityLabel("Reading size").accessibilityValue("\(Int(percent)) percent")
                    Text("\(Int(percent))%").monospacedDigit()
                    Button("Apply", action: apply)
                        .buttonStyle(StickerButton(design: design))
                        .disabled(Int(percent) == Int((DesktopReadability.factor * 100).rounded()))
                }
                Text("Enlarge text, icons and spacing together. At 100% your individual sizes are unchanged. Extra shortcuts stay under Apps or More.")
                Divider()
                Toggle("Hold Shift while dragging a window to snap it", isOn: $snap)
                    .onChange(of: snap) { DesktopSnapping.enabled = snap }
                Text("Start on the title bar. Use the sides for halves, corners for quarters and the top for thirds. Release over the highlighted area. Let go of Shift to cancel.")
                if snap && !DesktopSnapping.hasAccess {
                    Label("Window snapping needs Accessibility access for A-Worthy Desktop.", systemImage: "hand.raised")
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func apply() {
        guard Int(percent) != Int((DesktopReadability.factor * 100).rounded()) else { return }
        WorkspaceSnapshots.shared.checkpoint("Before changing reading size")
        DesktopReadability.set(Int(percent))
        controller.repairPanels()
    }
}

struct ConfigurationCard: View {
    let design: ThemeStyle
    private let store = WorkspaceSnapshots.shared
    @State private var items: [WorkspaceSnapshots.Item] = []
    @State private var queued: UUID?
    @State private var proposed: WorkspaceSnapshots.Item?
    @State private var message = ""
    @State private var label = ""
    @State private var expanded = false

    var body: some View {
        StickerCard(design: design) {
            VStack(alignment: .leading, spacing: 13) {
                CardTitle(title: "Settings snapshots", symbol: "clock.arrow.circlepath", design: design, mascot: "mascot-topic_checklist")
                Text("Keep your launcher, Dock, workspaces, appearance and Shitbox preferences on this Mac. Documents, notes, clipboard history and iPhone renewal stay separate.")
                HStack {
                    TextField("Snapshot name", text: $label)
                    Button("Save snapshot", systemImage: "plus") {
                        let name = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
                        update("Saved your settings.") {
                            try store.save(name.isEmpty ? "My setup" : name)
                            label = ""
                        }
                    }.buttonStyle(StickerButton(design: design, primary: true))
                }
                if queued != nil {
                    Button("Cancel restore on next launch") {
                        update("Restore cancelled.") { try store.schedule(nil) }
                    }
                }
                if !message.isEmpty { Text(message).foregroundStyle(design.color("accent-ink")) }
                DisclosureGroup("Saved and automatic snapshots (\(items.count))", isExpanded: $expanded) {
                    ForEach(items) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.label).bold().lineLimit(2)
                                Text(item.created.formatted(date: .abbreviated, time: .standard))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(queued == item.id ? "Queued" : "Restore") { proposed = item }
                                .disabled(queued == item.id)
                                .buttonStyle(StickerButton(design: design))
                            if !item.automatic && item.label != "Before 0.5" {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    update("Snapshot removed.") { try store.remove(item) }
                                }.labelStyle(.iconOnly).disabled(queued == item.id)
                            }
                        }.padding(.vertical, 6)
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { message = store.notice ?? ""; refresh() }
        .onChange(of: expanded) { if expanded { refresh() } }
        .alert("Restore on the next launch?", isPresented: Binding(get: { proposed != nil },
               set: { if !$0 { proposed = nil } }), presenting: proposed) { item in
            Button("Cancel", role: .cancel) {}
            Button("Queue restore") { update("Quit and reopen A-Worthy Desktop when ready.") { try store.schedule(item) } }
        } message: { item in
            Text("“\(item.label)” will replace the current app settings when A-Worthy Desktop next starts. Your current configuration will be backed up first. Dock and wallpaper preferences may change.")
        }
    }

    private func refresh() { items = store.list(); queued = store.pendingID }
    private func update(_ success: String, _ action: () throws -> Void) {
        do { try action(); message = success; refresh() } catch { message = error.localizedDescription }
    }
}
