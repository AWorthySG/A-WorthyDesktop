import SwiftUI
import UniformTypeIdentifiers

public struct WindowProjectsMenu: View {
    @ObservedObject private var manager = WindowProjectManager.shared
    @ObservedObject private var privacy = DesktopPrivacy.shared
    public init() {}

    public var body: some View {
        Section {
            Button("Arrange two windows", systemImage: "rectangle.split.2x1", action: manager.arrange)
            Button("Save this desktop’s layout", systemImage: "square.and.arrow.down", action: manager.saveLayout)
            Button("Restore this desktop’s layout", systemImage: "arrow.counterclockwise", action: manager.restoreLayout)
            if !privacy.policy.active {
                Menu("Never move") { ExcludedAppsMenu() }
            }
        }.disabled(manager.busy)
        if !manager.message.isEmpty {
            Text(manager.message)
        }
        if !privacy.policy.active && !manager.settings.projects.isEmpty {
            Section("Resume project") {
                ForEach(manager.settings.projects) { project in
                    Button(project.name) { manager.resume(project) }.disabled(manager.busy)
                }
            }
        }
    }
}

private struct ExcludedAppsMenu: View {
    @ObservedObject private var manager = WindowProjectManager.shared

    private var available: [String: String] {
        var result = manager.settings.excluded
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier, let name = app.localizedName { result[id] = name }
        }
        return result
    }

    var body: some View {
        let apps = available
        ForEach(apps.keys.sorted { (apps[$0] ?? "") < (apps[$1] ?? "") }, id: \.self) { id in
            Toggle(apps[id] ?? id, isOn: Binding(get: { manager.excluded(id) }, set: { on in
                manager.edit { $0.excluded[id] = on ? apps[id] : nil }
            }))
        }
        Divider()
        Button("Choose another app…") {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL.applicationDirectory
            panel.begin { response in
                guard response == .OK, let url = panel.url, let id = LauncherEntry.applicationIdentifier(url) else { return }
                manager.edit { $0.excluded[id] = url.deletingPathExtension().lastPathComponent }
            }
        }
    }
}

public struct WindowProjectsCard: View {
    @ObservedObject private var manager = WindowProjectManager.shared
    @ObservedObject private var privacy = DesktopPrivacy.shared
    @State private var draft: NamedWindowProject?

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Windows & projects", systemImage: "macwindow.on.rectangle")
                    .font(TopBarTypography.font(18, weight: 900))
                Spacer()
                if !privacy.policy.active {
                    Menu("Never move (\(manager.settings.excluded.count))") { ExcludedAppsMenu() }
                        .fixedSize().disabled(manager.busy)
                }
            }
            Group {
                HStack {
                    Button("Side by side", systemImage: "rectangle.split.2x1", action: manager.arrange)
                    Button("Save layout", systemImage: "square.and.arrow.down", action: manager.saveLayout)
                    Button("Restore", systemImage: "arrow.counterclockwise", action: manager.restoreLayout)
                }
                Text("Split the front two app windows or save their positions along with your other visible windows. Each desktop keeps its own layout on the main display.")
                    .foregroundStyle(.secondary)
                if !DockBadgeReader.isAllowed {
                    Label("To move windows, allow A-Worthy Desktop in System Settings → Privacy & Security → Accessibility.", systemImage: "lock")
                }
                Toggle("Only position newly opened windows", isOn: option(\.onlyNew))
                Toggle("Use saved app sizes for new windows", isOn: option(\.useSizes))
                    .disabled(!manager.settings.onlyNew)
                Text("Automatic placement uses Keep windows below the launcher. Turn on the first option to preserve manual changes. Saved sizes use the frontmost saved window for each app.")
                    .foregroundStyle(.secondary)
            }.disabled(manager.busy)
            if !manager.message.isEmpty {
                Text(manager.message).font(TopBarTypography.font(13, weight: 800))
            }
            Divider()
            if privacy.policy.active {
                Label("Project names are hidden during classroom privacy.", systemImage: "shield")
            } else {
                HStack {
                    Text("Resume a project").font(TopBarTypography.font(15, weight: 850))
                    Spacer()
                    Button("New project", systemImage: "plus") { draft = NamedWindowProject(name: "") }
                }
                ForEach(manager.settings.projects) { project in
                    HStack {
                        Image(systemName: "square.stack.3d.up.fill").foregroundStyle(.teal)
                        VStack(alignment: .leading) {
                            Text(project.name).font(TopBarTypography.font(14, weight: 800))
                            Text(project.targets.map(\.title).joined(separator: " · "))
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Edit") { draft = project }.accessibilityLabel("Edit " + project.name)
                        Button("Resume", systemImage: "play.fill") { manager.resume(project) }
                            .accessibilityLabel("Resume " + project.name)
                    }
                    .padding(9)
                    .background(.mint.opacity(0.09).gradient, in: RoundedRectangle(cornerRadius: 11))
                }
                Text("Resume opens the apps, folders and links you choose. It can also restore the positions of matching app windows on this desktop.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(TopBarTypography.font(13, weight: 650))
        .fixedSize(horizontal: false, vertical: true)
        .disabled(manager.busy)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.secondary.opacity(0.25)))
        .sheet(item: $draft) { ProjectEditor(project: $0) }
        .onChange(of: privacy.policy.active) { if privacy.policy.active { draft = nil } }
    }

    private func option(_ path: WritableKeyPath<WindowProjectSettings, Bool>) -> Binding<Bool> {
        Binding(get: { manager.settings[keyPath: path] }, set: { value in
            manager.edit { $0[keyPath: path] = value }
        })
    }
}

private struct ProjectEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = WindowProjectManager.shared
    @State var project: NamedWindowProject
    @State private var link = ""
    @State private var deleting = false
    @State private var warning = ""

    private var editing: Bool { manager.settings.projects.contains { $0.id == project.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editing ? "Edit project" : "New project").font(TopBarTypography.font(21, weight: 900))
            TextField("Project name", text: $project.name)
            HStack {
                Button("Add apps…", systemImage: "app") { choose(app: true) }
                Button("Add folders…", systemImage: "folder") { choose(app: false) }
                Spacer()
            }
            HStack {
                TextField("https://… or a localhost link", text: $link)
                Button("Add link") {
                    if let target = WindowProjectTarget.website(link) {
                        add(target)
                        link = ""
                    }
                }.disabled(WindowProjectTarget.website(link) == nil)
            }
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(project.targets, id: \.self) { item in
                        HStack {
                            Image(systemName: item.kind == .app ? "app" : item.kind == .folder ? "folder" : "globe")
                            Text(item.title).lineLimit(1).help(item.url.isFileURL ? item.url.path : item.url.absoluteString)
                            Spacer()
                            Button("Remove", systemImage: "minus.circle") {
                                project.targets.removeAll { $0 == item }
                                if let bundle = item.bundle { project.layout.removeAll { $0.bundle == bundle } }
                            }.labelStyle(.iconOnly).accessibilityLabel("Remove " + item.title)
                        }.padding(6)
                    }
                }
            }.frame(height: 146).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("Capture app positions") {
                    let layout = manager.capture(for: project.targets)
                    if !layout.isEmpty { project.layout = layout }
                }.disabled(!project.targets.contains { $0.kind == .app })
                if !project.layout.isEmpty {
                    Text("\(project.layout.count) saved")
                    Button("Clear positions") { project.layout = [] }
                }
            }
            Text("Choose a unique name and add an item. Capture only records positions for selected apps visible on this desktop. Save links without passwords or private tokens.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !warning.isEmpty { Text(warning) }
            if !manager.message.isEmpty { Text(manager.message) }
            HStack {
                if editing {
                    Button("Delete project", role: .destructive) { deleting = true }
                        .confirmationDialog("Remove this project? Your apps and folders stay in place.", isPresented: $deleting) {
                            Button("Delete project", role: .destructive) {
                                if manager.edit({ $0.projects.removeAll { $0.id == project.id } }) { dismiss() }
                            }
                        }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    project.name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if manager.edit({ prefs in
                        if let index = prefs.projects.firstIndex(where: { $0.id == project.id }) {
                            prefs.projects[index] = project
                        } else { prefs.projects.append(project) }
                    }) { dismiss() }
                }
                .disabled(!manager.settings.valid(project) || !link.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 510).font(TopBarTypography.font(14, weight: 680))
        .onAppear { manager.message = "" }
    }

    private func choose(app: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = !app
        panel.canChooseFiles = app
        panel.allowsMultipleSelection = true
        if app {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL.applicationDirectory
        }
        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls {
                if let target = WindowProjectTarget.local(url), target.kind == (app ? .app : .folder) {
                    add(target)
                } else {
                    warning = "Choose an installed app or an ordinary folder."
                }
            }
        }
    }

    private func add(_ target: WindowProjectTarget) {
        guard !project.targets.contains(target) else { warning = "Already added."; return }
        project.targets.append(target)
        warning = ""
    }
}
