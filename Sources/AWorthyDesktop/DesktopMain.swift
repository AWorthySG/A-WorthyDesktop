import AppKit
import DesktopCore
import DesktopFeatures
import DesktopPresentation
import SwiftUI

/// Keeps A-Worthy running after its window closes, so the top bar, companion, launcher shortcut and
/// agenda stay on every desktop. Notes whether macOS opened the app as a login item.
@MainActor
final class DesktopAppDelegate: NSObject, NSApplicationDelegate {
    /// Cleared once the window has been closed for a login launch, so it can be reopened later.
    static var launchedAtLogin = false

    // The open-application Apple event is current while this runs, and before any window appears.
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return }
        Self.launchedAtLogin = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Gives the model a way to reopen the manager window, and closes it after a login launch.
private struct ManagerWindowHooks: ViewModifier {
    let model: DesktopModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content.onAppear {
            model.openManagerWindow = { openWindow(id: "main") }
            if model.consumeDesktopOnlyLaunch() || DesktopAppDelegate.launchedAtLogin {
                DesktopAppDelegate.launchedAtLogin = false
                dismissWindow(id: "main")
            }
        }
    }
}

private struct AWorthyDesktopApplication: App {
    @NSApplicationDelegateAdaptor(DesktopAppDelegate.self) private var delegate
    @StateObject private var model: DesktopModel

    init() {
        let root = URL.applicationSupportDirectory.appendingPathComponent("A-Worthy Desktop", isDirectory: true)
        DesktopModel.restoreSettingsOnLaunch(root: root)
        _model = StateObject(wrappedValue: DesktopModel(root: root, bundledDirectory: DesktopMain.themeDirectory,
                                                        demo: false))
    }

    var body: some Scene {
        Window("A-Worthy Desktop", id: "main") {
            DesktopWindow(model: model)
                .modifier(ManagerWindowHooks(model: model))
                .preferredColorScheme(model.appearance == .system ? nil : model.appearance == .dark ? .dark : .light)
                .onOpenURL { url in
                    if url.scheme == "aworthydesktop" {
                        switch url.host {
                        case "themes": model.page = .themes
                        case "companion": model.page = .companion
                        default: break
                        }
                    }
                    if let title = LessonFolderLink.eventTitle(in: url) { model.features.openLessonFolder(titled: title) }
                }
        }
        .defaultSize(width: 1070, height: 708)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open A-Worthy Shitbox", action: model.features.showInbox)
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Open Launcher", action: model.features.showLauncher)
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
    }
}

@main
enum DesktopMain {
    static var themeDirectory: URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Theme", isDirectory: true),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    @MainActor
    static func main() throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard let operation = arguments.first, operation == "--smoke-test" || operation == "--render-preview" else {
            AWorthyDesktopApplication.main()
            return
        }
        // A command-line render or smoke test must never present the manager or take focus.
        NSApplication.shared.setActivationPolicy(.prohibited)
        arguments.removeFirst()
        guard let storage = arguments.first else { throw CocoaError(.fileNoSuchFile) }
        let model = DesktopModel(root: URL(fileURLWithPath: storage, isDirectory: true), bundledDirectory: themeDirectory,
                                 demo: true)
        if let status = model.status { throw NSError(domain: "AWorthyDesktop", code: 1,
                                                     userInfo: [NSLocalizedDescriptionKey: status]) }
        try model.pack.validate()
        guard DesktopTypography.isBundled else {
            throw NSError(domain: "AWorthyDesktop", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Bundled Nunito font could not be registered."])
        }
        if themeDirectory != nil, model.resource("wallpaper-light") == nil || model.resource("wallpaper-dark") == nil {
            throw CocoaError(.fileReadCorruptFile)
        }
        if operation == "--smoke-test" {
            let expectedStickers = Set(model.pack.assets.keys.filter { $0.hasPrefix("sticker-") })
            let loadedStickers = Set(model.features.availableMascotStickers.map(\.assetKey))
            guard expectedStickers.isSubset(of: loadedStickers) else { throw CocoaError(.fileReadCorruptFile) }
            model.setAppearance(.light)
            guard model.appearance == .light && model.status == nil else { throw CocoaError(.fileWriteUnknown) }
            model.setAppearance(.dark)
            guard model.appearance == .dark && model.status == nil else { throw CocoaError(.fileWriteUnknown) }
            model.restoreOriginals()
            guard model.appearance == .system && model.outstanding.isEmpty && model.issues.isEmpty else {
                throw CocoaError(.fileWriteUnknown)
            }
            print("A-Worthy Desktop smoke test passed. Theme, font, appearance persistence and restore verified.")
            return
        }
        guard (3...4).contains(arguments.count), let choice = AppearanceChoice(rawValue: arguments[2]) else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = NSApplication.shared
        model.appearance = choice
        if arguments.count == 4, let page = DesktopPage(rawValue: arguments[3]) { model.page = page }
        let scheme: ColorScheme = choice == .dark ? .dark : .light
        let scene = Group {
            if arguments.count == 4 && arguments[3] == "Shortcuts" {
                LauncherRowsPreview(dark: choice == .dark)
            } else if arguments.count == 4 && arguments[3] == "Docks" {
                DockWorkspacePreview(dark: choice == .dark)
            } else {
                DesktopWindow(model: model, snapshot: true).frame(width: 1070, height: 708)
            }
        }.environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: URL(fileURLWithPath: arguments[1]), options: .atomic)
    }
}
