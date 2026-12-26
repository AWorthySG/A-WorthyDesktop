import AppKit
import DesktopCore
import DesktopFeatures
import DesktopIntegrations
import DesktopPresentation
import ServiceManagement
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

/// A still picture for each of the three workspace desktops.
struct DesktopWallpapersView: View {
    @ObservedObject var model: DesktopModel
    let design: ThemeStyle
    /// Set on the Set up page while the pictures are off. Shows the choices without the switch.
    var choosingOnly = false

    private var locked: Bool { model.isDemo || !(model.desktopActionsUnlocked || choosingOnly) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "A picture for each desktop", symbol: "rectangle.3.group", design: design, mascot: "mascot-home")
            Text("Choose a still picture for Teaching, Development and Administration. A-Worthy changes a desktop’s picture when you open that desktop, and keeps the earlier picture so it can come back.")
                .font(DesktopTypography.font(13))
                .foregroundStyle(design.color("text-sec"))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(DesktopWallpapers.numbers), id: \.self) { desktop in
                row(desktop)
            }
            if !choosingOnly {
                Toggle("Change the picture when I switch desktops", isOn: Binding(
                    get: { model.desktopWallpapers.enabled },
                    set: { model.setDesktopWallpapers($0) }
                ))
                .font(DesktopTypography.font(12, weight: 700))
                .disabled(locked)
            }
            Text("In System Settings › Wallpaper, turn off Show on all Spaces. With it on, macOS gives every desktop the same picture. Pictures change while one display is connected. Other desktops keep their own picture.")
                .font(DesktopTypography.font(12, weight: 650))
                .foregroundStyle(design.color("text-sec"))
                .fixedSize(horizontal: false, vertical: true)
            if let note = model.desktopWallpaperNote {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(DesktopTypography.font(12, weight: 700))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.desktopWallpapers.awaitingReturn, id: \.self) { desktop in
                Label("Desktop \(desktop) gets its earlier picture back when you next open it.",
                      systemImage: "clock.arrow.circlepath")
                    .font(DesktopTypography.font(12, weight: 700))
            }
        }
    }

    private func row(_ desktop: Int) -> some View {
        let picture = model.desktopWallpapers.picture(for: desktop).map { URL(fileURLWithPath: $0) }
        let shape = RoundedRectangle(cornerRadius: 8)
        return HStack(spacing: 12) {
            Group {
                if let image = MascotImageCache.shared.image(picture) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    design.color("bg-muted")
                }
            }
            .frame(width: 96, height: 60)
            .clipShape(shape)
            .overlay(shape.strokeBorder(design.color("ink").opacity(0.12), lineWidth: 1))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Desktop \(desktop) · \(DockWorkspace.automatic(desktop: desktop).rawValue)")
                    .font(DesktopTypography.font(14, weight: 850))
                Text(picture == nil ? "No picture chosen. This desktop keeps its own." : "Picture chosen.")
                    .font(DesktopTypography.font(12, weight: 650))
                    .foregroundStyle(design.color("text-sec"))
            }
            Spacer()
            Button(picture == nil ? "Choose picture" : "Change picture") { model.chooseDesktopPicture(desktop) }
                .buttonStyle(StickerButton(design: design))
            if picture != nil {
                Button("Remove") { model.removeDesktopPicture(desktop) }
                    .buttonStyle(StickerButton(design: design))
            }
        }
        .disabled(locked)
    }
}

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
            CardTitle(title: restoring ? "Guided restore" : "Dock, menu bar and wallpaper", symbol: "slider.horizontal.3", design: design, mascot: "mascot-settings")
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
    let renewal: InboxRenewalController
    @ViewState private var hasWindowAccess = false
    let design: ThemeStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StickerCard(design: design) {
                HStack(alignment: .center, spacing: 24) {
                    companionControls
                    if let preview = controller.mascotPreviewImage {
                        Image(nsImage: preview)
                            .resizable()
                            .scaledToFit()
                            .padding(12)
                            .frame(width: 174, height: 194)
                            .background(design.color("bg-muted"), in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityHidden(true)
                    }
                }
            }
            InboxRenewalView(controller: renewal, design: design)
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 11) {
                    CardTitle(title: "Menu bar", symbol: "menubar.rectangle", design: design, mascot: "mascot-settings")
                    Text("Open the A-Worthy manager and launcher from a menu bar item.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                    Toggle("Show A-Worthy in the menu bar", isOn: Binding(get: { controller.menuBarVisible },
                                                                         set: controller.setMenuBarVisible))
                    Divider().padding(.vertical, 3)
                    Toggle("Show A-Worthy top bar", isOn: Binding(get: { controller.topBarVisible },
                                                                  set: controller.setTopBarVisible))
                    Text("Adds an A-Worthy strip below the macOS menu bar with Wi-Fi, battery, the clock and shortcuts.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                    if controller.topBarVisible {
                        Toggle("Keep windows below the launcher", isOn: Binding(get: { controller.fitWindowsBelowTopBar },
                                                                               set: controller.setFitWindowsBelowTopBar))
                            .padding(.leading, 20)
                            .onAppear { hasWindowAccess = controller.windowAccessAllowed }
                            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                                hasWindowAccess = controller.windowAccessAllowed
                            }
                        Text("When you open an app or bring a window forward, it moves below the launcher if needed. Tall windows get shorter to fit. Full screen stays unchanged.")
                            .font(DesktopTypography.font(13))
                            .foregroundStyle(design.color("text-sec"))
                            .padding(.leading, 20)
                        if controller.fitWindowsBelowTopBar && !hasWindowAccess {
                            Button("Allow Accessibility access to move other apps’ windows", action: controller.requestWindowAccess)
                                .padding(.leading, 20)
                        }
                    }
                    Divider().padding(.vertical, 3)
                    Toggle("Use the A-Worthy dock", isOn: Binding(get: { controller.dockVisible },
                                                                  set: controller.setDockVisible))
                    Text("Shows your Dock apps along the bottom in the A-Worthy style, with one icon per app. Windows open and maximise above it. Minimised windows return when you click their app. Turn this off to put the macOS Dock back as it was.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                    if controller.dockVisible {
                        DockWorkspaceControls(controller: controller)
                        Toggle("Automatically hide the dock", isOn: Binding(get: { controller.dockAutoHide },
                                                                           set: controller.setDockAutoHide))
                            .padding(.leading, 20)
                        Text("Slides the dock away until you move the pointer to the bottom of the screen, so windows can use the full height.")
                            .font(DesktopTypography.font(13))
                            .foregroundStyle(design.color("text-sec"))
                            .padding(.leading, 20)
                    }
                    Divider().padding(.vertical, 3)
                    Toggle("Show A-Worthy logo on the desktop", isOn: Binding(get: { controller.watermarkVisible },
                                                                              set: controller.setWatermarkVisible))
                        .disabled(!controller.watermarkAvailable && !controller.watermarkVisible)
                    Text("Draws the A-Worthy Education logo faintly on the left of every display, behind your desktop icons.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                }
            }
            StickerCard(design: design) { everyday }
            StickerCard(design: design) { lessons }
            if let message = controller.lastError {
                Text(message).foregroundStyle(design.color("accent-ink"))
            }
        }
    }

    private var everyday: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "Every desktop, every day", symbol: "bolt", design: design, mascot: "mascot-revision_tools")
            Text("The top bar, companion and launcher appear on every desktop Space. Restore original appearance turns all of these off again.")
                .font(DesktopTypography.font(13))
                .foregroundStyle(design.color("text-sec"))
            Picker("Open the launcher from any app", selection: Binding(
                get: { controller.launcherHotkey },
                set: controller.setLauncherHotkey
            )) {
                Text("Off").tag(LauncherHotkey?.none)
                ForEach(LauncherHotkey.allCases) { Text($0.label).tag(Optional($0)) }
            }
            .fixedSize(horizontal: true, vertical: false)
            Divider().padding(.vertical, 3)
            Toggle("Open A-Worthy Desktop when I log in", isOn: Binding(get: { controller.launchAtLogin },
                                                                       set: controller.setLaunchAtLogin))
            if controller.launchAtLogin && controller.loginItemStatus == .requiresApproval {
                HStack {
                    Text("macOS needs your approval in Login Items.")
                        .font(DesktopTypography.font(12, weight: 700))
                        .foregroundStyle(design.color("accent-ink"))
                    Button("Open Login Items", action: controller.openLoginItemsSettings)
                        .buttonStyle(StickerButton(design: design))
                }
            }
            Text("At login the app starts without its window, so only your desktop surfaces appear.")
                .font(DesktopTypography.font(12))
                .foregroundStyle(design.color("text-sec"))
            Divider().padding(.vertical, 3)
            Toggle("Show today’s calendar and reminders", isOn: Binding(get: { controller.agendaVisible },
                                                                       set: controller.setAgendaVisible))
            Text("Adds your next lesson to the top bar and a Today list to the menu bar panel and widget. A-Worthy reads Calendar and Reminders, and only writes reminders you add from the launcher.")
                .font(DesktopTypography.font(12))
                .foregroundStyle(design.color("text-sec"))
            if controller.agendaVisible && controller.agendaAccess == .denied {
                HStack {
                    Text("Calendar or Reminders access is off.")
                        .font(DesktopTypography.font(12, weight: 700))
                        .foregroundStyle(design.color("accent-ink"))
                    Button("Open Privacy Settings", action: controller.openAgendaPrivacySettings)
                        .buttonStyle(StickerButton(design: design))
                }
            }
        }
    }

    private var lessons: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "Lessons", symbol: "graduationcap", design: design, mascot: "mascot-calendar_lessons")
            Text("Lessons with a Zoom, Meet, Teams or Lessonspace link get a Join button in the top bar, the Today list and the launcher.")
                .font(DesktopTypography.font(13))
                .foregroundStyle(design.color("text-sec"))
            Group {
                Toggle("Switch work mode with my calendar", isOn: Binding(get: { controller.autoModes },
                                                                         set: controller.setAutoModes))
                Text("Teaching during a lesson, Marking during an event with “marking” in its title, Personal otherwise. A mode you pick by hand lasts until the next lesson starts or ends.")
                    .font(DesktopTypography.font(12))
                    .foregroundStyle(design.color("text-sec"))
                Toggle("Nudge me 5 minutes before a lesson", isOn: Binding(get: { controller.lessonNudges },
                                                                          set: controller.setLessonNudges))
                Text("Shows a notification with Join and Open Lesson Folder, and the companion bounces.")
                    .font(DesktopTypography.font(12))
                    .foregroundStyle(design.color("text-sec"))
            }
            .disabled(!controller.agendaVisible)
            if !controller.agendaVisible {
                Text("Turn on “Show today’s calendar and reminders” to use these.")
                    .font(DesktopTypography.font(12, weight: 700))
                    .foregroundStyle(design.color("accent-ink"))
            }
            Divider().padding(.vertical, 3)
            Text("Student folders")
                .font(DesktopTypography.font(14, weight: 850))
            Text(controller.studentFoldersRoot.map { root in
                "\(controller.studentFolders.count) folders in “\(root.lastPathComponent)”. A lesson whose title contains a folder’s name opens that folder, and the launcher finds them by name."
            } ?? "Choose the folder that holds one subfolder per student or class.")
                .font(DesktopTypography.font(12))
                .foregroundStyle(design.color("text-sec"))
            HStack {
                Button("Choose Folder…", action: controller.chooseStudentFoldersRoot)
                    .buttonStyle(StickerButton(design: design))
                Button("Reload", action: controller.refreshStudentFolders)
                    .buttonStyle(StickerButton(design: design))
                    .disabled(controller.studentFoldersRoot == nil)
            }
            Text("Tip: type “remind call the bookshop 4pm” in the launcher to add a reminder.")
                .font(DesktopTypography.font(12))
                .foregroundStyle(design.color("text-sec"))
        }
    }

    private var companionControls: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "A-Worthy desktop companion", symbol: "sparkles", design: design, mascot: "mascot-classes_groups")
            Text("Choose a sticker and a corner. The companion stays still when idle and follows macOS Reduce Motion.")
                .font(DesktopTypography.font(14))
                .foregroundStyle(design.color("text-sec"))
            if !controller.availableMascotStickers.isEmpty {
                Picker("Sticker", selection: Binding(get: { controller.mascotSticker }, set: { sticker in
                    if let sticker { controller.setMascotSticker(sticker) }
                })) {
                    ForEach(controller.availableMascotStickers) { sticker in Text(sticker.label).tag(Optional(sticker)) }
                }
                .fixedSize(horizontal: true, vertical: false)
            } else if !controller.mascotAvailable {
                Text("This theme doesn’t include a companion sticker.")
                    .font(DesktopTypography.font(12, weight: 700))
                    .foregroundStyle(design.color("text-sec"))
            }
            Toggle("Show desktop companion", isOn: Binding(get: { controller.mascotVisible },
                                                          set: controller.setMascotVisible))
                .disabled(!controller.mascotAvailable)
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
