import AppKit
import Combine
import DesktopCore
import SwiftUI
import UniformTypeIdentifiers

/// Top-bar order is independent of Dock order and lesson modes. In particular,
/// "Codex" is a separate slot here even if ChatGPT owns the grouped Dock tile.
enum StripPins {
    static let count = 6
    static let choices = [
        "Whiteboard", "LMS", "PDFgear", "Calculator", "Class", "Shitbox",
        "ChatGPT", "Codex", "Claude", "GitHub", "Adventure", "Lure Master",
        "WhatsApp", "Telegram", "Mail", "Calendar", "Drive", "Reminders",
        "Chrome", "Safari", "Finder", "Terminal", "Claude Duet"
    ]

    static func standard(_ layout: DockWorkspace) -> [String] {
        switch layout {
        case .teaching: Array(choices[0..<6])
        case .development: Array(choices[6..<12])
        case .administration: Array(choices[12..<18])
        case .classic: ["Telegram", "WhatsApp", "Whiteboard", "LMS", "Adventure", "Lure Master"]
        }
    }

    static func valid(_ pin: String) -> Bool {
        choices.contains(pin) || (pin.hasPrefix("/") && pin.lowercased().hasSuffix(".app"))
    }

    static func title(_ pin: String) -> String {
        if pin.hasPrefix("/") { return URL(fileURLWithPath: pin).deletingPathExtension().lastPathComponent }
        return pin == "Class" ? "Class Files" : pin
    }
}

/// All changes are local. The only user-selected paths stored here are applications.
/// There is no filesystem scanning, periodic layout polling or automatic app launch.
@MainActor
public final class SmartLauncherPreferences: ObservableObject {
    public static let shared = SmartLauncherPreferences()
    private let defaults: UserDefaults
    private enum Key {
        static let follow = "LauncherStrip.follow"
        static let compact = "LauncherStrip.compact"
        static let gradients = "LauncherStrip.gradients"
        static let time = "LauncherStrip.timeOfDay"
        static let animations = "LauncherStrip.animations"
        static let icons = "LauncherStrip.icons"
        static let captions = "LauncherStrip.captions"
        static func pins(_ layout: DockWorkspace) -> String { "LauncherStrip.pins." + layout.rawValue }
    }

    @Published var follow: Bool { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(follow, forKey: Key.follow) } }
    @Published public var compact: Bool { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(compact, forKey: Key.compact) } }
    @Published public var gradients: Bool { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(gradients, forKey: Key.gradients) } }
    @Published public var timeOfDay: Bool { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(timeOfDay, forKey: Key.time) } }
    @Published public var animations: Bool { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(animations, forKey: Key.animations) } }
    @Published var icons: Int { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(icons, forKey: Key.icons) } }
    @Published var captions: Int { didSet { WorkspaceSnapshots.beforeEditing(defaults); defaults.set(captions, forKey: Key.captions) } }
    @Published private var pins: [DockWorkspace: [String]] = [:]
    public var iconSide: CGFloat { (compact ? 44 : CGFloat(icons)) * DesktopReadability.factor }
    public var captionSize: CGFloat { compact ? 14 : CGFloat(captions) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        follow = defaults.object(forKey: Key.follow) as? Bool ?? true
        compact = defaults.bool(forKey: Key.compact)
        gradients = defaults.object(forKey: Key.gradients) as? Bool ?? true
        timeOfDay = defaults.object(forKey: Key.time) as? Bool ?? true
        animations = defaults.bool(forKey: Key.animations)
        let side = defaults.integer(forKey: Key.icons)
        let size = defaults.integer(forKey: Key.captions)
        icons = (44...56).contains(side) ? side : 52
        captions = (14...18).contains(size) ? size : 16
        for layout in DockWorkspace.allCases {
            if let row = defaults.stringArray(forKey: Key.pins(layout)),
               row.count == StripPins.count, Set(row).count == row.count, row.allSatisfy(StripPins.valid) {
                pins[layout] = row
            }
        }
    }

    func layout(desktop: Int?) -> DockWorkspace { follow ? .automatic(desktop: desktop) : .classic }

    func row(_ layout: DockWorkspace) -> [String] { pins[layout] ?? StripPins.standard(layout) }

    @discardableResult
    func put(_ pin: String, at position: Int, on layout: DockWorkspace) -> Bool {
        var row = row(layout)
        guard StripPins.valid(pin), row.indices.contains(position), row[position] != pin else { return false }
        if let previous = row.firstIndex(of: pin) {
            row.swapAt(previous, position)
        } else { row[position] = pin }
        pins[layout] = row
        WorkspaceSnapshots.beforeEditing(defaults)
        defaults.set(row, forKey: Key.pins(layout))
        return true
    }

    func reset(_ layout: DockWorkspace) {
        pins.removeValue(forKey: layout)
        WorkspaceSnapshots.beforeEditing(defaults)
        defaults.removeObject(forKey: Key.pins(layout))
    }

    func putApplication(_ url: URL, at position: Int, on layout: DockWorkspace) {
        guard StripApplications.isApplication(url) else { return }
        // Recognise installed apps that already own a sticker when dragged in from Finder.
        let known = Bundle(url: url)?.bundleIdentifier.flatMap { id in
            WorkspaceTool.allCases.first { $0.bundleIDs.contains(id) }?.rawValue ??
            QuickApps.catalogue.first { entry in
                guard case .application(let ids, _, _) = entry.target else { return false }
                return ids.contains(id)
            }?.name
        }
        put(known ?? url.standardizedFileURL.path, at: position, on: layout)
    }

    func chooseApplication(at position: Int, on layout: DockWorkspace) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = "Pin app"
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            self?.putApplication(url, at: position, on: layout)
        }
    }

    /// The same tints are used for the settings preview, strip and Dock.
    public func gradient(for layout: DockWorkspace, date: Date, dark: Bool) -> LinearGradient {
        let hue: Double = switch layout {
        case .teaching: 0.43
        case .development: 0.59
        case .administration: 0.086
        case .classic: 0.76
        }
        let period = Calendar.current.component(.hour, from: date)
        let accent: Double = if !timeOfDay { hue + 0.06 }
            else if (5..<12).contains(period) { 0.14 }
            else if (12..<18).contains(period) { 0.49 }
            else { 0.76 }
        let colors = [hue, hue, accent].enumerated().map { offset, value in
            Color(hue: value, saturation: (dark ? 0.38 : 0.135) * (offset == 1 ? 0.58 : 1),
                  brightness: dark ? 0.22 : 0.995)
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

@MainActor
enum StripApplications {
    static func isApplication(_ url: URL) -> Bool {
        guard url.isFileURL, (url.host ?? "").isEmpty, url.pathExtension.lowercased() == "app",
              let values = try? url.resourceValues(forKeys: [.isApplicationKey, .isSymbolicLinkKey]),
              values.isApplication == true, values.isSymbolicLink != true else { return false }
        return Bundle(url: url)?.executableURL != nil
    }

    static func target(_ pin: String) -> QuickApps.App? {
        if pin.hasPrefix("/") {
            let url = URL(fileURLWithPath: pin)
            guard isApplication(url) else { return nil }
            return QuickApps.App(name: StripPins.title(pin), url: url,
                                 icon: NSWorkspace.shared.icon(forFile: pin), isWebsite: false)
        }
        if let item = QuickApps.catalogue.first(where: { $0.name == pin }),
           let app = QuickApps.resolve(pin, item.target) { return app }
        guard let tool = WorkspaceTool(rawValue: pin) else { return nil }
        return QuickApps.resolve(pin, .application(bundleIDs: tool.bundleIDs,
                                                   fallback: tool.website?.absoluteString))
    }

    static func open(_ pin: String, inbox: () -> Void, classFiles: () -> Void) {
        if pin == "Shitbox" { inbox(); return }
        if pin == "Class" { classFiles(); return }
        if let app = target(pin) { QuickApps.open(app); return }
        let alert = NSAlert()
        alert.messageText = "Couldn’t find " + StripPins.title(pin)
        alert.informativeText = "Drag an installed app onto this shortcut or choose another app in A-Worthy Settings."
        alert.runModal()
    }
}

/// Load only the six current icons. Avoid touching app bundles again when the clock refreshes.
struct StripSticker: View {
    let pin: String
    let side: CGFloat
    @State private var fallback: NSImage?

    var body: some View {
        Group {
            if let image = DockStickers.shared[pin] ?? fallback {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: pin == "Shitbox" ? "tray.full" : pin == "Class" ? "folder" : "app.dashed")
                    .resizable().scaledToFit().padding(8)
            }
        }
        .frame(width: side, height: side)
        .task(id: pin) {
            fallback = nil
            guard DockStickers.shared[pin] == nil else { return }
            fallback = StripApplications.target(pin)?.icon
        }
    }
}

/// The drag token holds a slot number, never a private application path.
/// Dropping from Finder validates an application and only pins it.
struct StripPinEditing: ViewModifier {
    @ObservedObject var style: SmartLauncherPreferences
    let layout: DockWorkspace
    let index: Int
    @State private var targeted = false
    private var prefix: String { "aworthy-strip/" + layout.rawValue + "/" }

    func body(content: Content) -> some View {
        content
            .overlay { if targeted {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }}
            .onDrag { NSItemProvider(object: (prefix + String(index)) as NSString) }
            .onDrop(of: [.fileURL, .plainText], isTargeted: $targeted) { items in
                guard items.count == 1, let provider = items.first else { return false }
                let file = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                let identifier = file ? UTType.fileURL.identifier : UTType.plainText.identifier
                let marker = prefix
                provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in
                    guard let data, data.count < 8192 else { return }
                    Task { @MainActor in
                        if file, let url = URL(dataRepresentation: data, relativeTo: nil) {
                            style.putApplication(url, at: index, on: layout)
                        } else if !file, let token = String(data: data, encoding: .utf8),
                                  token.hasPrefix(marker), let source = Int(token.dropFirst(marker.count)),
                                  (0..<StripPins.count).contains(source) {
                            style.put(style.row(layout)[source], at: index, on: layout)
                        }
                    }
                }
                return true
            }
    }
}

/// Designed for both the wide Companion page and a narrow preferences window.
/// Choosing a preview here does not activate or switch to that desktop.
public struct SmartLauncherControls: View {
    @ObservedObject private var style = SmartLauncherPreferences.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing: DockWorkspace

    public init(controller: DesktopFeaturesController) {
        let layout = DockWorkspace.automatic(desktop: controller.workspacePreferences.desktop)
        _editing = State(initialValue: layout == .classic ? .teaching : layout)
    }

    private var active: DockWorkspace { style.follow ? editing : .classic }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Launcher shortcuts", systemImage: "square.grid.3x2")
                .font(TopBarTypography.font(16, weight: 900))
            Toggle("Change shortcuts with each desktop", isOn: $style.follow)
            if style.follow {
                Picker("Edit shortcuts", selection: $editing) {
                    ForEach([DockWorkspace.teaching, .development, .administration, .classic], id: \.self) { item in
                        Text(item == .classic ? "Other" : item.rawValue).tag(item)
                    }
                }.labelsHidden().pickerStyle(.segmented)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 118), spacing: 6)], spacing: 8) {
                ForEach(Array(style.row(active).enumerated()), id: \.element) { index, pin in
                    slot(pin, index: index)
                }
            }
            .animation(style.animations && !reduceMotion ? .easeInOut(duration: 0.2) : nil,
                       value: style.row(active))
            .padding(10)
            .background {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                if style.gradients {
                    shape.fill(style.gradient(for: active, date: Date(), dark: scheme == .dark))
                } else { shape.fill(Color.secondary.opacity(0.09)) }
            }
            HStack(alignment: .top) {
                Text("Drag two shortcuts to swap them. Click a slot or drop an app from Finder to pin it. Press ⌃⌥1 to ⌃⌥6 to open a slot.")
                    .font(TopBarTypography.font(13, weight: 650)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset row") { style.reset(active) }
                    .disabled(style.row(active) == StripPins.standard(active))
            }
            Divider()
            Toggle("Compact layout", isOn: $style.compact)
            VStack(spacing: 6) {
                Stepper("Launcher icons  ·  \(Int(style.iconSide)) pt", value: $style.icons, in: 44...56, step: 2)
                Stepper("Launcher text  ·  \(Int((style.captionSize * DesktopReadability.factor).rounded())) pt", value: $style.captions, in: 14...18)
            }.disabled(style.compact)
            Toggle("Pastel gradients by desktop", isOn: $style.gradients)
            Toggle("Vary the colours in the morning, afternoon and evening", isOn: $style.timeOfDay)
                .disabled(!style.gradients)
            Toggle("Gentle animations", isOn: $style.animations)
                .help("Respects the Mac’s Reduce Motion setting.")
        }
        .font(TopBarTypography.font(14, weight: 720))
        .padding(.vertical, 8)
    }

    private func slot(_ pin: String, index: Int) -> some View {
        Menu {
            Button("Choose an app…") { style.chooseApplication(at: index, on: active) }
            Divider()
            ForEach(StripPins.choices, id: \.self) { choice in
                Button(StripPins.title(choice)) { style.put(choice, at: index, on: active) }
                    .disabled(choice == pin)
            }
        } label: {
            VStack(spacing: 3) {
                StripSticker(pin: pin, side: style.iconSide)
                Text(StripPins.title(pin))
                    .font(TopBarTypography.font(13, weight: 850))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.8),
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain)
        .help("Change slot \(index + 1) · " + StripPins.title(pin))
        .accessibilityLabel("Slot \(index + 1), " + StripPins.title(pin))
        .modifier(StripPinEditing(style: style, layout: active, index: index))
    }
}

/// The packaging preview uses the real defaults and the bundled artwork. It
/// never reads the user's saved pins or draws a screenshot of their desktop.
public struct LauncherRowsPreview: View {
    let dark: Bool
    public init(dark: Bool) { self.dark = dark }
    public var body: some View {
        let ink = dark ? Color.white : Color(red: 0.13, green: 0.19, blue: 0.29)
        let style = SmartLauncherPreferences.shared
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("A-Worthy").font(TopBarTypography.font(26, weight: 950))
                Text("Launcher shortcuts").font(TopBarTypography.font(25, weight: 750))
            }
            .padding(.bottom, 5)
            ForEach(Array([DockWorkspace.teaching, .development, .administration].enumerated()), id: \.offset) { index, space in
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 8) {
                        Text(String(index + 1)).font(TopBarTypography.font(14, weight: 950))
                            .frame(width: 26, height: 26)
                            .background(ink.opacity(0.1), in: Circle())
                        Text(space.rawValue).font(TopBarTypography.font(18, weight: 900))
                    }.padding(.leading, 5)
                    HStack(spacing: 6) {
                        ForEach(StripPins.standard(space), id: \.self) { pin in
                            VStack(spacing: 5) {
                                StripSticker(pin: pin, side: 60)
                                Text(StripPins.title(pin)).font(TopBarTypography.font(14, weight: 850))
                                    .lineLimit(1).minimumScaleFactor(0.85)
                            }.frame(width: 105)
                        }
                    }
                }.padding(18)
                .background(style.gradient(for: space, date: Date(), dark: dark), in: RoundedRectangle(cornerRadius: 21))
                .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(ink.opacity(0.18), lineWidth: 1))
            }
            Text("Control + Option + 1–6 opens the matching shortcut on your current desktop.")
                .font(TopBarTypography.font(14, weight: 700)).foregroundStyle(ink.opacity(0.8))
        }
        .foregroundStyle(ink).padding(26)
        .background(dark ? Color(red: 0.08, green: 0.10, blue: 0.16) : Color(red: 1, green: 0.99, blue: 0.97))
    }
}
