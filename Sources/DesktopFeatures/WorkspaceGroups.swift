import AppKit
import DesktopCore
import SwiftUI

/// Group membership follows real apps, even when a pinned shortcut replaces a running tile.
private struct WorkspaceGroup: Identifiable, Codable {
    struct Member: Identifiable, Codable { let id, name: String }
    var id = UUID()
    var name = ""
    var mascot = "classes_groups"
    var apps: [Member] = []
}

@MainActor
struct WorkspaceGroups: View {
    @ObservedObject var model: DockModel
    let palette: DesktopFeaturesPalette
    @AppStorage("WorkspaceAppGroups") private var storage = Data()
    init(model: DockModel, palette: DesktopFeaturesPalette) { self.model = model; self.palette = palette }
    private var groups: [WorkspaceGroup] { (try? JSONDecoder().decode([WorkspaceGroup].self, from: storage)) ?? [] }

    private var entries: [DockLayout.Entry] { model.pinned + model.extras }
    private static let mascots = ["classes_groups", "mathematics", "chemistry", "economics", "biology",
                                  "english", "revision_tools", "documents", "home", "resource_library"]
    private static let artwork: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in mascots {
            guard let url = Bundle.main.resourceURL?.appending(path: "Theme/assets/mascot-" + name + ".webp"),
                  let image = NSImage(contentsOf: url) else { continue }
            image.size = NSSize(width: 32, height: 32)
            images[name] = image
        }
        return images
    }()

    var body: some View {
        HStack(spacing: 10) {
            Button("New group", systemImage: "plus.circle") { edit(WorkspaceGroup()) }
                .fixedSize().tint(palette.focus)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(groups) { group in
                        Menu {
                            ForEach(group.apps) { member in
                                let entry = resolve(member)
                                Button(member.name) {
                                    guard let entry else { return }
                                    model.moreOpen = false
                                    DispatchQueue.main.async { model.click(entry) }
                                }.disabled(entry == nil)
                            }
                            Divider()
                            Button("Edit group…") { edit(group) }
                            Button("Delete group…", role: .destructive) { remove(group) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(nsImage: Self.artwork[group.mascot] ?? AWorthyIcon.image(.school))
                                    .resizable().scaledToFit().frame(width: 32, height: 32)
                                Text(group.name).lineLimit(1).font(TopBarTypography.font(15, weight: 900))
                            }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                }
            }.frame(height: 36)
        }
    }

    private func resolve(_ member: WorkspaceGroup.Member) -> DockLayout.Entry? {
        if let pin = entries.first(where: { model.bundleID(for: $0) == member.id }) { return pin }
        // A running app may have quit since the user added it. Respect the live lesson filter.
        guard !model.teaching, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: member.id) else { return nil }
        let pin = DockLayout.Pin(url: url, name: member.name, kind: .application)
        return .pinned(.init(pin: pin, targetBundleID: member.id), running: false)
    }

    private func remove(_ group: WorkspaceGroup) {
        model.moreOpen = false
        NSApp.activate()
        let prompt = NSAlert()
        prompt.messageText = "Delete “\(group.name)”?"
        prompt.informativeText = "Your apps and Dock pins will stay in place."
        prompt.addButton(withTitle: "Cancel")
        prompt.addButton(withTitle: "Delete group").hasDestructiveAction = true
        if prompt.runModal() == .alertSecondButtonReturn { save(groups.filter { $0.id != group.id }) }
    }
    private func save(_ changes: [WorkspaceGroup]) {
        if let data = try? JSONEncoder().encode(changes) { storage = data }
    }

    private func edit(_ group: WorkspaceGroup) {
        var choices = group.apps
        for entry in entries {
            guard let id = model.bundleID(for: entry), !choices.contains(where: { $0.id == id }) else { continue }
            choices.append(.init(id: id, name: model.name(for: entry)))
        }
        model.moreOpen = false
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = group.apps.isEmpty ? "New app group" : "Edit app group"
        alert.informativeText = "Choose a mascot and the apps to show together in More."
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 322))
        let field = NSTextField(string: group.name)
        field.frame = NSRect(x: 0, y: 292, width: 340, height: 26)
        field.placeholderString = "Group name"
        form.addSubview(field)
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 242, width: 340, height: 44), pullsDown: false)
        for key in Self.mascots {
            picker.addItem(withTitle: key.replacingOccurrences(of: "_", with: " ").capitalized)
            picker.lastItem?.image = Self.artwork[key]
        }
        picker.selectItem(at: Self.mascots.firstIndex(of: group.mascot) ?? 0)
        form.addSubview(picker)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 234))
        scroll.hasVerticalScroller = true
        let height = max(234, CGFloat(choices.count) * 28)
        let list = NSView(frame: NSRect(x: 0, y: 0, width: 310, height: height))
        let boxes = choices.enumerated().map { index, app in
            let box = NSButton(checkboxWithTitle: app.name, target: nil, action: nil)
            box.state = group.apps.contains { $0.id == app.id } ? .on : .off
            box.frame = NSRect(x: 6, y: height - CGFloat(index + 1) * 28, width: 300, height: 26)
            list.addSubview(box)
            return box
        }
        scroll.documentView = list
        list.scroll(NSPoint(x: 0, y: height - 234))
        form.addSubview(scroll)
        alert.accessoryView = form
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        while alert.runModal() == .alertFirstButtonReturn {
            var updated = group
            updated.name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.mascot = Self.mascots[picker.indexOfSelectedItem]
            updated.apps = zip(choices, boxes).compactMap { $1.state == .on ? $0 : nil }
            guard !updated.name.isEmpty, !updated.apps.isEmpty else {
                alert.informativeText = "Enter a group name and select at least one app."
                continue
            }
            var result = groups
            if let i = result.firstIndex(where: { $0.id == group.id }) { result[i] = updated }
            else { result.append(updated) }
            save(result)
            return
        }
    }
}
