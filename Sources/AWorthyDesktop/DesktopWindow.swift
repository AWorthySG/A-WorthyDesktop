import AppKit
import DesktopCore
import DesktopFeatures
import DesktopIntegrations
import DesktopPresentation
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct DesktopWindow: View {
    @ObservedObject var model: DesktopModel
    var snapshot = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DesktopReadability.key) private var readingPercent = 100
    @ViewState private var confirmRestore = false

    private var design: ThemeStyle { model.style(for: scheme) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topBar
                if snapshot {
                    contentColumn
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                        .clipped()
                } else {
                    ScrollView { contentColumn }
                }
            }
            .background(design.color("bg"))
        }
        .foregroundStyle(design.color("text"))
        .font(DesktopTypography.font(15))
        .id(readingPercent)
        .tint(design.color("accent-ink"))
        .frame(minWidth: 860, minHeight: 630)
        .environment(\.mascotResolver, model.resource)
        .onChange(of: scheme, initial: true) { _, value in model.refreshFeaturePalette(value) }
        .onChange(of: model.appearance) { _, _ in model.refreshFeaturePalette(scheme) }
        .onChange(of: model.pack) { _, _ in model.refreshFeaturePalette(scheme) }
        .sheet(item: $model.preview) { item in
            VStack(alignment: .leading, spacing: 16) {
                Text(item.title).font(DesktopTypography.font(27, weight: 900))
                Text(item.detail).font(DesktopTypography.font(15))
                HStack {
                    Spacer()
                    Button("Cancel") { model.preview = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Apply change") { model.apply(item) }
                        .buttonStyle(StickerButton(design: design, primary: true))
                }
            }
            .padding(26).frame(width: 430)
            .background(design.color("bg-card"))
        }
        .confirmationDialog("Restore original appearance?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore original appearance", role: .destructive, action: model.restoreOriginals)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A-Worthy restores the saved state for its changes and shows any manual steps or unavailable targets.")
        }
    }

    private var contentColumn: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let status = model.status {
                HStack(alignment: .top) {
                    Image(systemName: "info.circle").accessibilityHidden(true)
                    Text(status).font(DesktopTypography.font(13, weight: 650))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Dismiss", systemImage: "xmark", action: model.clearStatus)
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
                .padding(12)
                .background(design.color("bg-muted"), in: RoundedRectangle(cornerRadius: 12))
            }
            pageContent
        }
        .padding(.horizontal, 40)
        .padding(.top, 8)
        .padding(.bottom, 36)
        .frame(maxWidth: 1080)
        .frame(maxWidth: .infinity)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 25) {
            HStack(spacing: 10) {
                Group {
                    if let url = model.resource("brand-badge") ?? model.resource("brand-mark"), let logo = NSImage(contentsOf: url) {
                        Image(nsImage: logo).resizable().scaledToFit()
                    } else {
                        Image(systemName: "sparkle")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(design.color("accent-ink"))
                    }
                }
                .frame(width: 38, height: 38)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
                .accessibilityHidden(true)
                Text("A-Worthy\nDesktop")
                    .font(DesktopTypography.font(16, weight: 850))
                    .lineSpacing(-1)
            }
            .padding(.top, 23)
            .padding(.leading, 7)
            VStack(spacing: 4) {
                ForEach(DesktopPage.allCases) { page in
                    Button {
                        model.page = page
                    } label: {
                        HStack(spacing: 11) {
                            MascotIcon(model: model, sticker: page.sticker, symbol: page.symbol, size: 32 * DesktopReadability.factor)
                                .foregroundStyle(model.page == page ? design.color("accent-ink") : design.color("text-sec"))
                            Text(page == .surfaces ? "Desktop" : page.rawValue)
                                .font(DesktopTypography.font(14, weight: model.page == page ? 800 : 600))
                                .foregroundStyle(model.page == page ? design.color("text") : design.color("text-sec"))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                        .background {
                            if model.page == page {
                                RoundedRectangle(cornerRadius: 11)
                                    .fill(design.color("bg-card"))
                                    .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.page == page ? .isSelected : [])
                }
            }
            Spacer()
            HStack(spacing: 7) {
                Image(systemName: model.desktopActionsUnlocked ? "lock.open" : "lock")
                    .accessibilityHidden(true)
                Text(model.desktopActionsUnlocked ? "Desktop controls enabled" : "Review mode")
                    .font(DesktopTypography.font(12, weight: 750))
            }
            .foregroundStyle(design.color("text-sec"))
            .padding(.horizontal, 9)
            .padding(.bottom, model.version == nil ? 19 : 0)
            if let version = model.version {
                Text(version.label)
                    .font(DesktopTypography.font(12, weight: 600))
                    .foregroundStyle(design.color("text-sec"))
                    .help(version.detail + "\n" + Bundle.main.bundleURL.path)
                    .padding(.horizontal, 9)
                    .padding(.top, -17)
                    .padding(.bottom, 19)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 204 * DesktopReadability.factor)
        .background(design.color("bg-sidebar"))
        .overlay(alignment: .trailing) { Rectangle().fill(design.color("ink").opacity(0.08)).frame(width: 1) }
    }

    private var topBar: some View {
        HStack {
            Text(model.page.rawValue)
                .font(DesktopTypography.font(24, weight: 850))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if model.page == .themes {
                Button("Import theme", systemImage: "square.and.arrow.down") { model.importTheme() }
                    .buttonStyle(StickerButton(design: design))
            }
        }
        .padding(.horizontal, 40)
        .frame(height: 76)
    }

    @ViewBuilder private var pageContent: some View {
        switch model.page {
        case .setup: DesktopSetupView(model: model, controller: model.features, design: design)
        case .themes: themes
        case .surfaces: surfaces
        case .launcher: DesktopLauncherView(controller: model.features)
        case .workspaces: WorkspacePage(controller: model.features, design: design, demo: model.isDemo)
        case .companion: CompanionPage(controller: model.features, renewal: model.inboxRenewal, design: design)
        case .recovery: recovery
        }
    }

    private var themes: some View {
        VStack(alignment: .leading, spacing: 21) {
            StickerCard(design: design, insets: 26) {
                HStack(spacing: 26) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("ACTIVE THEME")
                            .font(DesktopTypography.font(11, weight: 800))
                            .tracking(0.8)
                            .foregroundStyle(design.color("text-sec"))
                        Text(model.pack.name)
                            .font(DesktopTypography.font(30, weight: 850))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Choose a light or dark look, then pick a sticker for your desktop companion.")
                            .font(DesktopTypography.font(14, weight: 550))
                            .foregroundStyle(design.color("text-sec"))
                            .fixedSize(horizontal: false, vertical: true)
                        if model.pack.id == "a-worthy", model.packDirectory == model.bundledDirectory {
                            Button("Customize desktop") { model.page = .surfaces }
                                .buttonStyle(StickerButton(design: design, primary: true))
                                .padding(.top, 3)
                        } else {
                            Button("Use A-Worthy theme") { model.useTheme(nil) }
                                .buttonStyle(StickerButton(design: design, primary: true))
                                .padding(.top, 3)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    wallpaperPreview
                        .frame(maxWidth: 440)
                        .frame(minWidth: 250)
                }
            }
            if model.resource("mascot-economics") != nil {
                StickerCard(design: design) {
                    VStack(alignment: .leading, spacing: 14) {
                        CardTitle(title: "Subjects", symbol: "books.vertical", design: design, mascot: "mascot-subjects")
                        SubjectStrip(model: model, design: design)
                    }
                }
            }
            if !model.savedThemes.isEmpty {
                StickerCard(design: design) {
                    HStack {
                        CardTitle(title: "Theme library", symbol: "books.vertical", design: design, mascot: "mascot-resource_library")
                        Spacer()
                        Picker("Active theme", selection: Binding(get: { model.selectedThemeID }, set: model.useTheme)) {
                            Text("A-Worthy Education").tag(nil as UUID?)
                            ForEach(model.savedThemes) { theme in Text(theme.name).tag(Optional(theme.id)) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
            }
            HStack(alignment: .top, spacing: 19) {
                StickerCard(design: design) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle(title: "Appearance", symbol: "circle.lefthalf.filled", design: design, mascot: "mascot-revision_tools")
                        HStack(spacing: 7) {
                            ForEach(AppearanceChoice.allCases) { mode in
                                Button(mode.title) { model.setAppearance(mode) }
                                    .buttonStyle(StickerButton(design: design, primary: model.appearance == mode))
                                    .accessibilityAddTraits(model.appearance == mode ? .isSelected : [])
                            }
                        }
                        Text("Changes the theme preview and A-Worthy surfaces.")
                            .font(DesktopTypography.font(12, weight: 650))
                            .foregroundStyle(design.color("text-sec"))
                    }
                }
                StickerCard(design: design) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle(title: "Restore", symbol: "arrow.counterclockwise", design: design, mascot: "mascot-topic_checklist")
                        Text("Review backups and return to your original appearance.")
                            .font(DesktopTypography.font(13, weight: 600))
                            .foregroundStyle(design.color("text-sec"))
                        Button("View recovery") { model.page = .recovery }
                            .buttonStyle(StickerButton(design: design))
                    }
                }
            }
        }
    }

    private var wallpaperPreview: some View {
        let mode = model.appearance.resolve(scheme).rawValue
        return ZStack(alignment: .bottom) {
            if let url = model.resource("wallpaper-" + mode), let image = NSImage(contentsOf: url) {
                GeometryReader { proxy in
                    Image(nsImage: image)
                        .resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                .accessibilityHidden(true)
            } else {
                design.color("bg-muted")
                Image(systemName: "sparkles").font(.system(size: 44, weight: .light))
                    .foregroundStyle(design.color("accent-ink"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 190)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(design.color("ink").opacity(0.12), lineWidth: 1))
        .accessibilityLabel("Desktop wallpaper preview")
    }

    private var unlock: some View {
        Toggle(isOn: $model.desktopActionsUnlocked) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Enable desktop controls").font(DesktopTypography.font(15, weight: 850))
                Text("Each change needs a separate confirmation and a verified backup.")
                    .font(DesktopTypography.font(12, weight: 650))
                    .foregroundStyle(design.color("text-sec"))
            }
        }
        .toggleStyle(.switch)
        .disabled(model.isDemo)
    }

    private var surfaces: some View {
        VStack(alignment: .leading, spacing: 20) {
            StickerCard(design: design) { unlock }
            HStack(alignment: .top, spacing: 19) {
                StickerCard(design: design) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle(title: "Wallpaper", symbol: "photo", design: design, mascot: "mascot-home")
                        Text("Static wallpaper on one display. With more than one desktop Space, first turn on Show wallpaper on all Spaces in the guided steps.")
                            .font(DesktopTypography.font(13))
                            .foregroundStyle(design.color("text-sec"))
                        Toggle("I use one desktop Space, or Show on all Spaces is on", isOn: $model.oneSpaceConfirmed)
                            .font(DesktopTypography.font(12, weight: 700))
                        Button("Review wallpaper") { model.previewWallpaper(scheme) }
                            .buttonStyle(StickerButton(design: design, primary: true))
                            .disabled(!model.desktopActionsUnlocked || !model.oneSpaceConfirmed ||
                                      model.desktopWallpapers.enabled || model.desktopWallpapers.hasChanges)
                    }
                }
                StickerCard(design: design) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle(title: "Folder icon", symbol: "folder", design: design, mascot: "mascot-resource_library")
                        Text(model.selectedFolder.map(\.lastPathComponent) ?? "Choose a local folder with its default icon.")
                            .font(DesktopTypography.font(13))
                            .foregroundStyle(design.color("text-sec"))
                        Button("Choose folder") { model.chooseFolder() }
                            .buttonStyle(StickerButton(design: design))
                        Button("Review icon") { model.previewFolder(scheme) }
                            .buttonStyle(StickerButton(design: design, primary: true))
                            .disabled(!model.desktopActionsUnlocked || model.selectedFolder == nil)
                    }
                }
            }
            StickerCard(design: design) {
                DesktopWallpapersView(model: model, design: design)
            }
            StickerCard(design: design) {
                GuidedSettingsView(model: model, design: design)
            }
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 9) {
                    CardTitle(title: "Widgets", symbol: "rectangle.on.rectangle", design: design, mascot: "mascot-calendar_lessons")
                    Text("On the desktop, choose Edit Widgets and add A-Worthy Theme. Use the widget gallery again to remove it.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                    Text(WidgetThemeBridge.isConfigured ? "Theme settings sync to the widget." :
                         "This review build’s widget follows macOS appearance. Theme sync requires an App Group signed build.")
                        .font(DesktopTypography.font(12, weight: 650))
                        .foregroundStyle(design.color("text-sec"))
                }
            }
        }
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 20) {
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle(title: "Restore original appearance", symbol: "arrow.counterclockwise", design: design, mascot: "mascot-topic_checklist")
                    Text("Restore the earliest saved state for each A-Worthy change. Conflicts stay in the recovery list for review.")
                        .font(DesktopTypography.font(14))
                        .foregroundStyle(design.color("text-sec"))
                    if model.hasManagedDesktopChanges {
                        unlock
                        if model.hasWallpaperChanges {
                            Toggle("I use one desktop Space, or Show on all Spaces is on", isOn: $model.oneSpaceConfirmed)
                        }
                    }
                    Button("Restore original appearance") { confirmRestore = true }
                        .buttonStyle(StickerButton(design: design, primary: true))
                        .disabled(model.isDemo || model.hasManagedDesktopChanges && !model.desktopActionsUnlocked)
                }
            }
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 10) {
                    CardTitle(title: "Saved changes", symbol: "clock.arrow.circlepath", design: design, mascot: "mascot-resource_library")
                    FeatureRecoveryStatus(controller: model.features,
                                          hasOtherChanges: !model.outstanding.isEmpty || !model.pendingRecovery.isEmpty ||
                                              model.desktopWallpapers.enabled || model.desktopWallpapers.hasChanges,
                                          design: design)
                    if model.desktopWallpapers.enabled {
                        Label("A picture for each desktop", systemImage: "checkmark.shield")
                    }
                    ForEach(model.desktopWallpapers.awaitingReturn, id: \.self) { desktop in
                        Label("Desktop \(desktop) gets its earlier picture back when you next open it",
                              systemImage: "clock.arrow.circlepath")
                    }
                    ForEach(model.outstanding, id: \.self) { target in
                        Label(model.title(for: target), systemImage: "checkmark.shield")
                    }
                    ForEach(model.pendingRecovery, id: \.self) { target in
                        Label(model.title(for: target) + " needs recovery", systemImage: "exclamationmark.circle")
                    }
                    ForEach(model.issues) { issue in
                        Text(issue.message).foregroundStyle(design.color("text-sec"))
                    }
                }
            }
            if model.guidedRecords.contains(where: { $0.stage != .restored }) {
                StickerCard(design: design) {
                    GuidedSettingsView(model: model, design: design, restoring: true)
                }
            }
        }
    }
}

/// Looks up a theme asset by key; the window injects the active theme's lookup.
private struct MascotResolverKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (String) -> URL? = { _ in nil }
}

extension EnvironmentValues {
    var mascotResolver: @MainActor @Sendable (String) -> URL? {
        get { self[MascotResolverKey.self] }
        set { self[MascotResolverKey.self] = newValue }
    }
}

/// A card heading with the theme's mascot sticker, or `symbol` when the theme has none.
struct CardTitle: View {
    let title: String
    let symbol: String
    let design: ThemeStyle
    var mascot: String? = nil
    @Environment(\.mascotResolver) private var resolve

    var body: some View {
        HStack(spacing: 10) {
            if let mascot, let image = MascotImageCache.shared.image(resolve(mascot)) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(design.color("text-sec"))
                    .frame(width: 22)
                    .accessibilityHidden(true)
            }
            Text(title).font(DesktopTypography.font(16, weight: 800))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A calm card: soft surface, hairline edge and a faint shadow.
struct StickerCard<Content: View>: View {
    let design: ThemeStyle
    var insets: CGFloat = 20
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(insets)
            .background {
                shape.fill(design.color("bg-card"))
                    .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
                shape.strokeBorder(design.color("ink").opacity(0.08), lineWidth: 1)
            }
    }
}

struct StickerButton: ButtonStyle {
    let design: ThemeStyle
    var primary = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesktopTypography.font(13, weight: 750))
            .foregroundStyle(primary ? .white : design.color("text"))
            .padding(.horizontal, 14 * DesktopReadability.factor)
            .padding(.vertical, 8 * DesktopReadability.factor)
            .background(primary ? design.color("accent") : design.color("bg-muted"), in: Capsule())
            .overlay(Capsule().strokeBorder(design.color("ink").opacity(primary ? 0 : 0.08), lineWidth: 1))
            .opacity(isEnabled ? configuration.isPressed ? 0.75 : 1 : 0.45)
    }
}

/// The subject mascots in a row, each with its name.
struct SubjectStrip: View {
    @ObservedObject var model: DesktopModel
    let design: ThemeStyle

    private static let subjects = [("english", "English"), ("mathematics", "Maths"), ("economics", "Economics"),
                                   ("biology", "Biology"), ("chemistry", "Chemistry"), ("general_paper", "General Paper")]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Self.subjects, id: \.0) { key, name in
                if model.resource("mascot-" + key) != nil {
                    VStack(spacing: 7) {
                        MascotIcon(model: model, sticker: "mascot-" + key, symbol: "book", size: 56)
                        Text(name)
                            .font(DesktopTypography.font(12, weight: 700))
                            .foregroundStyle(design.color("text-sec"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Subjects: " + Self.subjects.map(\.1).joined(separator: ", "))
    }
}

private struct FeatureRecoveryStatus: View {
    @ObservedObject var controller: DesktopFeaturesController
    let hasOtherChanges: Bool
    let design: ThemeStyle

    var body: some View {
        if controller.hasChangesToRestore {
            Label("Launcher, top bar and companion", systemImage: "checkmark.shield")
        } else if !hasOtherChanges {
            Text("No app-managed changes to restore.").foregroundStyle(design.color("text-sec"))
        }
    }
}

/// A theme mascot sticker used as an icon, with an SF Symbol fallback for themes without one.
struct MascotIcon: View {
    @ObservedObject var model: DesktopModel
    let sticker: String
    let symbol: String
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let image = MascotImageCache.shared.image(model.resource(sticker)) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.55, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Decodes each sticker once; the sidebar redraws on every page change.
@MainActor
final class MascotImageCache {
    static let shared = MascotImageCache()
    private var images: [URL: NSImage] = [:]

    func image(_ url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let cached = images[url] { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        images[url] = image
        return image
    }
}
