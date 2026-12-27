import AppKit
import Combine
import DesktopCore
import SwiftUI

/// Preferences are local to this app. The original pins and launcher work modes are independent.
@MainActor
final class WorkspacePreferences: ObservableObject {
    private let defaults: UserDefaults
    private let spaces = DesktopSpaceObserver()
    private static let manualKey = "WorkspaceDockOverride"
    private static let sizeKey = "WorkspaceReadingSize"
    @Published private(set) var desktop: Int?
    @Published var manual: DockWorkspace? {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(manual?.rawValue, forKey: Self.manualKey) }
    }
    @Published var size: DockReadingSize {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(size.rawValue, forKey: Self.sizeKey) }
    }

    @Published var sensitivity: DockEdgeDepth {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(sensitivity.rawValue, forKey: "WorkspaceRevealSensitivity") }
    }
    @Published var grace: DockHideDelay {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(grace.rawValue, forKey: "WorkspaceHideDelay") }
    }
    @Published var showsHandle: Bool {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(showsHandle, forKey: "WorkspaceShowHandle") }
    }
    @Published var showsShelfCount: Bool {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(showsShelfCount, forKey: "WorkspaceShowShelfCount") }
    }

    @Published var unlocked: Bool {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(unlocked, forKey: "WorkspaceOrderUnlocked") }
    }
    @Published var magnification: Int {
        didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(magnification, forKey: "WorkspaceMagnification") }
    }

    init(defaults: UserDefaults = .standard, arguments: [String] = CommandLine.arguments) {
        self.defaults = defaults
        // During a background upgrade a full-screen Space has no ordinary desktop
        // number. Carry over the previous layout until the first real observation.
        if let i = arguments.firstIndex(of: "--resume-desktop"), arguments.indices.contains(i + 1),
           let n = Int(arguments[i + 1]), (1...3).contains(n) {
            desktop = n
        }
        sensitivity = defaults.string(forKey: "WorkspaceRevealSensitivity").flatMap(DockEdgeDepth.init(rawValue:)) ?? .normal
        grace = defaults.string(forKey: "WorkspaceHideDelay").flatMap(DockHideDelay.init(rawValue:)) ?? .normal
        showsHandle = defaults.object(forKey: "WorkspaceShowHandle") as? Bool ?? true
        showsShelfCount = defaults.object(forKey: "WorkspaceShowShelfCount") as? Bool ?? true
        unlocked = defaults.bool(forKey: "WorkspaceOrderUnlocked")
        let zoom = defaults.object(forKey: "WorkspaceMagnification") as? Int
        magnification = zoom.flatMap { [0, 10, 20].contains($0) ? $0 : nil } ?? 10
        manual = defaults.string(forKey: Self.manualKey).flatMap(DockWorkspace.init(rawValue:))
        size = defaults.string(forKey: Self.sizeKey).flatMap(DockReadingSize.init(rawValue:)) ?? .large
    }

    var layout: DockWorkspace { manual ?? .automatic(desktop: desktop) }
    var title: String {
        if manual != nil { return layout.rawValue }
        guard let desktop else { return "Choose layout" }
        return "\(desktop) · \(layout.rawValue)"
    }

    private var orderKey: String { "DockOrder." + layout.rawValue }
    var orderedTools: [WorkspaceTool] {
        let original = layout.tools
        guard let names = defaults.stringArray(forKey: orderKey) else { return original }
        var saved = names.compactMap(WorkspaceTool.init(rawValue:))
        guard saved.count == names.count, Set(saved).count == saved.count else { return original }
        // Read pre-menu orders without rewriting the user's preferences. The first
        // ChatGPT or Codex slot becomes the shared menu, leaving other tools in order.
        if !saved.contains(.safari), layout != .classic {
            if layout == .development {
                guard let codex = saved.firstIndex(of: .codex),
                      let chat = saved.firstIndex(of: .chatGPT) else { return original }
                saved.remove(at: max(codex, chat))
                saved[min(codex, chat)] = .chatGPT
                guard let chrome = saved.firstIndex(of: .chrome) else { return original }
                saved.insert(.safari, at: chrome + 1)
            } else {
                saved.append(.safari)
            }
        }
        return saved.count == original.count && Set(saved) == Set(original) ? saved : original
    }

    func resetOrder() {
        objectWillChange.send()
        WorkspaceSnapshots.beforeEditing(defaults)
        defaults.removeObject(forKey: orderKey)
    }

    /// A drop exchanges just the two tools. No other slot changes and the utility buttons stay put.
    func swap(_ source: String, with destination: WorkspaceTool) -> Bool {
        guard unlocked, let other = WorkspaceTool(rawValue: source), other != destination else { return false }
        var order = orderedTools
        guard let from = order.firstIndex(of: other), let to = order.firstIndex(of: destination) else { return false }
        order.swapAt(from, to)
        objectWillChange.send()
        WorkspaceSnapshots.beforeEditing(defaults)
        defaults.set(order.map(\.rawValue), forKey: orderKey)
        return true
    }

    func start() {
        spaces.start { [weak self] number in
            // During a swipe, keep the last known layout instead of flashing the classic Dock.
            if let number { self?.desktop = number }
        }
    }

    func stop() { spaces.stop(); desktop = nil }
}

struct WorkspaceChoices: View {
    @ObservedObject var settings: WorkspacePreferences

    var body: some View {
        Picker("Dock layout", selection: $settings.manual) {
            Text("Follow desktops").tag(DockWorkspace?.none)
            ForEach(DockWorkspace.allCases, id: \.self) { layout in
                Text(layout.rawValue).tag(Optional(layout))
            }
        }
        .pickerStyle(.inline)
        Divider()
        if settings.layout != .classic {
            Toggle("Allow drag to rearrange", isOn: $settings.unlocked)
            Button("Reset this layout’s order", action: settings.resetOrder)
                .disabled(settings.orderedTools == settings.layout.tools)
            Picker("Hover magnification", selection: $settings.magnification) {
                Text("Off").tag(0)
                Text("10%").tag(10)
                Text("20%").tag(20)
            }
        }
        Menu("Auto-hide & Shelf") { DockEdgeControls(settings: settings) }
        Picker("Icon and caption size", selection: $settings.size) {
            ForEach(DockReadingSize.allCases, id: \.self) { size in
                Text("\(size.rawValue) · \(Int((size.font * DesktopReadability.factor).rounded())) pt").tag(size)
            }
        }
    }
}

struct WorkspaceSwitcher: View {
    @ObservedObject private var privacy = DesktopPrivacy.shared
    @ObservedObject var settings: WorkspacePreferences
    let compact: Bool
    let inbox: () -> Void
    var topBar = false

    var body: some View {
        let menu = Menu {
            WorkspaceChoices(settings: settings)
            Divider()
            ClassroomMenuItem()
            Menu("Windows & projects") { WindowProjectsMenu() }
            Button("Open A-Worthy Shitbox", action: inbox)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: privacy.policy.active ? "checkmark.shield.fill" : "rectangle.3.group.fill")
                if !compact {
                    Text(settings.title)
                } else if let desktop = settings.desktop, settings.manual == nil {
                    Text("\(desktop)")
                } else {
                    Text(String(settings.layout.rawValue.prefix(3)))
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy))
            }
            .font(TopBarTypography.font(topBar ? 16 : 13, weight: 900))
            .fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4)
            .frame(minHeight: topBar ? TopBarLayout.buttonSide : nil)
            .background(StickerPalette.mint.opacity(0.26), in: RoundedRectangle(cornerRadius: topBar ? 13 : 8))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Dock layout · " + settings.title)
        .accessibilityLabel("Dock layout, " + settings.title)
        if topBar {
            menu.menuStyle(.button).buttonStyle(.plain).controlSize(.large)
        } else {
            menu.menuStyle(.borderlessButton)
        }
    }
}

public struct DockWorkspaceControls: View {
    @ObservedObject private var settings: WorkspacePreferences
    private let inbox: () -> Void

    public init(controller: DesktopFeaturesController) {
        settings = controller.workspacePreferences
        inbox = { [weak controller] in controller?.showInbox() }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Dock layout").font(TopBarTypography.font(16, weight: 900))
                Spacer()
                Button("Open Shitbox", systemImage: "tray.full", action: inbox)
            }
            Picker("Dock layout", selection: $settings.manual) {
                Text("Follow desktops").tag(DockWorkspace?.none)
                ForEach(DockWorkspace.allCases, id: \.self) { layout in
                    Text(layout.rawValue).tag(Optional(layout))
                }
            }.labelsHidden()
            Text("Desktop 1 · Teaching     2 · Development     3 · Administration")
                .font(TopBarTypography.font(14, weight: 800))
            Text(settings.manual == nil
                 ? "Other desktops keep the Classic Dock. Switching layouts leaves your windows and lesson timer alone."
                 : "This layout stays on all desktops until you choose Follow desktops.")
                .font(TopBarTypography.font(13, weight: 600)).foregroundStyle(.secondary)
            Picker("Workspace icons and captions", selection: $settings.size) {
                ForEach(DockReadingSize.allCases, id: \.self) { size in
                    Text("\(size.rawValue) · \(Int((size.font * DesktopReadability.factor).rounded())) pt").tag(size)
                }
            }.pickerStyle(.segmented)
            DisclosureGroup("Auto-hide & Shelf") {
                VStack(alignment: .leading, spacing: 8) {
                    DockEdgeControls(settings: settings)
                    Text("Move to the bottom edge to reveal the Dock. Drop files onto Shitbox, then click its Shelf count on any desktop. Originals stay in place.")
                        .font(TopBarTypography.font(13, weight: 600)).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }
        }.padding(.vertical, 8)
    }
}

/// Off-screen proof using the same live tiles, without starting observers or changing preferences.
public struct DockWorkspacePreview: View {
    private let model: DockModel
    private let palette: DesktopFeaturesPalette

    public init(dark: Bool) {
        model = DockModel()
        model.refreshPins()
        palette = .standard(dark: dark)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(1...3, id: \.self) { number in
                let layout = DockWorkspace.automatic(desktop: number)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        Text("Desktop \(number)")
                            .font(TopBarTypography.font(18, weight: 900))
                            .padding(.horizontal, 15).padding(.vertical, 6)
                            .foregroundStyle(StickerPalette.ink)
                            .background([StickerPalette.mint, StickerPalette.lens, StickerPalette.gold][number - 1], in: Capsule())
                        Text(layout.rawValue).font(TopBarTypography.font(27, weight: 950))
                            .foregroundStyle(Color(nsColor: palette.foreground))
                    }
                    DockBar(model: model, palette: palette, screenWidth: 1470, previewLayout: layout)
                }
            }
        }
        .padding(36)
        .background(palette.dark ? Color(red: 0.1, green: 0.11, blue: 0.16) : StickerPalette.cream)
    }
}
