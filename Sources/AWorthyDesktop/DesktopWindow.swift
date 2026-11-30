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
    @ViewState private var confirmRestore = false

    private var design: ThemeStyle { model.style(for: scheme) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topBar
                Divider().overlay(design.color("ink").opacity(0.12))
                if snapshot {
                    contentColumn
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollView { contentColumn }
                }
            }
            .background {
                design.color("bg")
                Canvas { context, size in
                    for y in stride(from: 13.0, to: size.height, by: 22) {
                        for x in stride(from: 11.0, to: size.width, by: 22) {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)),
                                         with: .color(design.color("text").opacity(0.13)))
                        }
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .foregroundStyle(design.color("text"))
        .font(DesktopTypography.font(15))
        .tint(design.color("accent-ink"))
        .frame(minWidth: 860, minHeight: 630)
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
        VStack(alignment: .leading, spacing: 21) {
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
        .padding(.horizontal, 34)
        .padding(.vertical, 27)
        .frame(maxWidth: 1180)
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
                .frame(width: 39, height: 39)
                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(design.color("ink"), lineWidth: 1))
                .accessibilityHidden(true)
                Text("A-Worthy\nDesktop")
                    .font(DesktopTypography.font(17, weight: 900))
                    .lineSpacing(-1)
            }
            .padding(.top, 23)
            .padding(.leading, 7)
            VStack(spacing: 5) {
                ForEach(DesktopPage.allCases) { page in
                    Button {
                        model.page = page
                    } label: {
                        HStack(spacing: 11) {
                            MascotIcon(model: model, sticker: page.sticker, symbol: page.symbol, size: 30)
                                .foregroundStyle(model.page == page ? design.color("accent-ink") : design.color("text-sec"))
                                .opacity(model.page == page ? 1 : 0.88)
                            Text(page == .surfaces ? "Desktop" : page.rawValue)
                                .font(DesktopTypography.font(14, weight: model.page == page ? 850 : 675))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                        .background(model.page == page ? design.color("bg-card") : .clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(model.page == page ? design.color("ink") : .clear, lineWidth: 1))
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
            .padding(.bottom, 19)
        }
        .padding(.horizontal, 17)
        .frame(width: 191)
        .background(design.color("bg-sidebar"))
        .overlay(alignment: .trailing) { Rectangle().fill(design.color("ink").opacity(0.19)).frame(width: 1) }
    }

    private var topBar: some View {
        HStack {
            Text(model.page.rawValue)
                .font(DesktopTypography.font(19, weight: 900))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if model.page == .themes {
                Button { model.importTheme() } label: {
                    MascotLabel(title: "Import theme", model: model, sticker: "icon-import", symbol: "square.and.arrow.down")
                }
                    .buttonStyle(StickerButton(design: design))
            }
        }
        .padding(.horizontal, 34)
        .frame(height: 62)
        .background(design.color("bg-card"))
    }

    @ViewBuilder private var pageContent: some View {
        switch model.page {
        case .themes: themes
        case .surfaces: surfaces
        case .launcher: DesktopLauncherView(controller: model.features)
        case .companion: CompanionPage(controller: model.features, design: design)
        case .recovery: recovery
        }
    }

    private var themes: some View {
        VStack(alignment: .leading, spacing: 21) {
            StickerCard(design: design, insets: 23) {
                HStack(spacing: 22) {
                    VStack(alignment: .leading, spacing: 11) {
                        Label("Active theme", systemImage: "checkmark.circle")
                            .font(DesktopTypography.font(12, weight: 850))
                            .foregroundStyle(design.color("accent-ink"))
                        Text(model.pack.name)
                            .font(DesktopTypography.font(35, weight: 900))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Choose a light or dark look, then pick a sticker for your desktop companion.")
                            .font(DesktopTypography.font(14, weight: 550))
                            .foregroundStyle(design.color("text-sec"))
                            .fixedSize(horizontal: false, vertical: true)
                        if model.pack.id == "a-worthy", model.packDirectory == model.bundledDirectory {
                            Button { model.page = .surfaces } label: {
                    MascotLabel(title: "Customize desktop", model: model, sticker: "icon-desktop", symbol: "macwindow")
                }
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
                        .frame(maxWidth: 460)
                        .frame(minWidth: 250)
                }
            }
            if !model.savedThemes.isEmpty {
                StickerCard(design: design) {
                    HStack {
                        CardTitle(title: "Theme library", symbol: "books.vertical", design: design)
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
                        CardTitle(title: "Appearance", symbol: "circle.lefthalf.filled", design: design)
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
                        CardTitle(title: "Restore", symbol: "arrow.counterclockwise", design: design)
                        Text("Review backups and return to your original appearance.")
                            .font(DesktopTypography.font(13, weight: 600))
                            .foregroundStyle(design.color("text-sec"))
                        Button { model.page = .recovery } label: {
                    MascotLabel(title: "View recovery", model: model, sticker: "icon-restore", symbol: "arrow.right")
                }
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
            HStack(spacing: 7) {
                ForEach(["folder.fill", "sparkle", "paintpalette.fill"], id: \.self) { icon in
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(design.color("accent-ink"))
                        .frame(width: 21, height: 21)
                        .background(design.color("bg-muted"), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(5)
            .background(design.color("bg-card"), in: RoundedRectangle(cornerRadius: 8))
            .padding(.bottom, 8)
            .accessibilityHidden(true)
        }
        .frame(height: 195)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(design.color("ink"), lineWidth: 1.5))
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
                        CardTitle(title: "Wallpaper", symbol: "photo", design: design)
                        Text("Static wallpaper on one display. With more than one desktop Space, first turn on Show wallpaper on all Spaces in the guided steps.")
                            .font(DesktopTypography.font(13))
                            .foregroundStyle(design.color("text-sec"))
                        Toggle("I use one desktop Space, or Show on all Spaces is on", isOn: $model.oneSpaceConfirmed)
                            .font(DesktopTypography.font(12, weight: 700))
                        Button { model.previewWallpaper(scheme) } label: {
                    MascotLabel(title: "Review wallpaper", model: model, sticker: "icon-themes", symbol: "photo")
                }
                            .buttonStyle(StickerButton(design: design, primary: true))
                            .disabled(!model.desktopActionsUnlocked || !model.oneSpaceConfirmed)
                    }
                }
                StickerCard(design: design) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle(title: "Folder icon", symbol: "folder", design: design)
                        Text(model.selectedFolder.map(\.lastPathComponent) ?? "Choose a local folder with its default icon.")
                            .font(DesktopTypography.font(13))
                            .foregroundStyle(design.color("text-sec"))
                        Button { model.chooseFolder() } label: {
                    MascotLabel(title: "Choose folder", model: model, sticker: "icon-folder", symbol: "folder")
                }
                            .buttonStyle(StickerButton(design: design))
                        Button("Review icon") { model.previewFolder(scheme) }
                            .buttonStyle(StickerButton(design: design, primary: true))
                            .disabled(!model.desktopActionsUnlocked || model.selectedFolder == nil)
                    }
                }
            }
            StickerCard(design: design) {
                GuidedSettingsView(model: model, design: design)
            }
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 9) {
                    CardTitle(title: "Widgets", symbol: "rectangle.on.rectangle", design: design)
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
                    CardTitle(title: "Restore original appearance", symbol: "arrow.counterclockwise", design: design)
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
                    CardTitle(title: "Saved changes", symbol: "clock.arrow.circlepath", design: design)
                    FeatureRecoveryStatus(controller: model.features,
                                          hasOtherChanges: !model.outstanding.isEmpty || !model.pendingRecovery.isEmpty,
                                          design: design)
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

struct CardTitle: View {
    let title: String
    let symbol: String
    let design: ThemeStyle

    var body: some View {
        Label(title, systemImage: symbol)
            .font(DesktopTypography.font(17, weight: 875))
            .symbolRenderingMode(.monochrome)
            .accessibilityAddTraits(.isHeader)
    }
}

struct StickerCard<Content: View>: View {
    let design: ThemeStyle
    var insets: CGFloat = 18
    @ViewBuilder let content: Content

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 15)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(insets)
            .background {
                outline.fill(design.color("ink-shadow")).offset(x: 4, y: 4)
                outline.fill(design.color("bg-card"))
                outline.strokeBorder(design.color("ink"), lineWidth: 1.5)
            }
    }
}

struct StickerButton: ButtonStyle {
    let design: ThemeStyle
    var primary = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesktopTypography.font(12.5, weight: 850))
            .foregroundStyle(primary ? .white : design.color("text"))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(primary ? design.color("accent") : design.color("bg-card"), in: Capsule())
            .overlay(Capsule().strokeBorder(design.color("ink"), lineWidth: 1))
            .opacity(isEnabled ? configuration.isPressed ? 0.72 : 1 : 0.43)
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

/// A button label with a mascot sticker in place of the usual symbol.
struct MascotLabel: View {
    let title: String
    @ObservedObject var model: DesktopModel
    let sticker: String
    let symbol: String

    var body: some View {
        Label {
            Text(title)
        } icon: {
            MascotIcon(model: model, sticker: sticker, symbol: symbol, size: 24)
        }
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
