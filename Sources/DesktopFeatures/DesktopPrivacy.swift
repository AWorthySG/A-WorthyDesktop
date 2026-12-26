import AppKit
import SwiftUI

extension Notification.Name {
    static let desktopPrivacyChanged = Notification.Name("sg.aworthy.desktop.privacyChanged")
}

/// A manual choice made during a lesson applies to that lesson only. A manual
/// shield already enabled before the lesson remains enabled when it ends.
struct PrivacyPolicy: Equatable {
    var manual = false
    var teaching = false
    var mirrored = false
    var duringTeaching = true
    var duringMirroring = true
    var override: Bool?
    var automatic: Bool { teaching && duringTeaching || mirrored && duringMirroring }
    var active: Bool { automatic ? override ?? true : manual }

    mutating func set(_ on: Bool) {
        if automatic { override = on } else { manual = on }
    }

    mutating func update(lesson: Bool? = nil, mirror: Bool? = nil, lessons: Bool? = nil, mirrors: Bool? = nil) {
        let oldLesson = teaching && duringTeaching
        let oldMirror = mirrored && duringMirroring
        if let lesson { teaching = lesson }
        if let mirror { mirrored = mirror }
        if let lessons { duringTeaching = lessons }
        if let mirrors { duringMirroring = mirrors }
        if !automatic || (!oldLesson && teaching && duringTeaching) || (!oldMirror && mirrored && duringMirroring) {
            override = nil
        }
    }
}

@MainActor
final class DesktopPrivacy: NSObject, ObservableObject {
    static let shared = DesktopPrivacy()
    static var active: Bool { shared.policy.active }
    static func toggle() { shared.set(!active) }
    @Published private(set) var policy = PrivacyPolicy()
    private var started = false
    private let defaults = UserDefaults.standard

    func start() {
        guard !started else { return }
        started = true
        var initial = PrivacyPolicy()
        initial.manual = defaults.bool(forKey: "ShieldManual")
        initial.duringTeaching = defaults.object(forKey: "ShieldLessons") as? Bool ?? true
        initial.duringMirroring = defaults.object(forKey: "ShieldMirrors") as? Bool ?? true
        apply(initial)
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        displayChanged()
    }

    @objc private func displayChanged() {
        let mirrored = NSScreen.screens.contains {
            guard let value = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsInMirrorSet(value.uint32Value) != 0
        }
        var next = policy
        next.update(mirror: mirrored)
        apply(next)
    }

    func set(_ on: Bool) {
        var next = policy
        next.set(on)
        defaults.set(next.manual, forKey: "ShieldManual")
        apply(next)
    }

    func lesson(_ on: Bool) {
        var next = policy
        next.update(lesson: on)
        apply(next)
    }

    func configure(lessons: Bool? = nil, mirroring: Bool? = nil) {
        var next = policy
        next.update(lessons: lessons, mirrors: mirroring)
        defaults.set(next.duringTeaching, forKey: "ShieldLessons")
        defaults.set(next.duringMirroring, forKey: "ShieldMirrors")
        apply(next)
    }

    private func apply(_ next: PrivacyPolicy) {
        guard next != policy else { return }
        let changed = next.active != policy.active
        policy = next
        guard changed else { return }
        if next.active { FolderStackPopup.close() }
        NotificationCenter.default.post(name: .desktopPrivacyChanged, object: nil)
    }
}

public struct ClassroomControls: View {
    public static var isActive: Bool { DesktopPrivacy.active }
    @ObservedObject private var privacy = DesktopPrivacy.shared
    public init() {}
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Classroom privacy", isOn: Binding(get: { privacy.policy.active }, set: privacy.set))
                .toggleStyle(.switch).font(.headline)
            Text("Masks A-Worthy lesson names, personal reminders, badges, previews and the framed launcher photo. Join and Whiteboard stay available.")
            Toggle("Turn on during Teach sessions", isOn: Binding(get: { privacy.policy.duringTeaching },
                    set: { privacy.configure(lessons: $0) }))
            Toggle("Turn on when mirroring a display", isOn: Binding(get: { privacy.policy.duringMirroring },
                    set: { privacy.configure(mirroring: $0) }))
            Label("For Zoom or Meet sharing, use the shield in the workspace menu. Other apps, Finder, widgets and macOS alerts stay under your control.",
                  systemImage: "info.circle").foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct ClassroomMenuItem: View {
    @ObservedObject private var privacy = DesktopPrivacy.shared
    var body: some View {
        Toggle(isOn: Binding(get: { privacy.policy.active }, set: privacy.set)) {
            Label("Classroom privacy", systemImage: privacy.policy.active ? "checkmark.shield.fill" : "shield")
        }
    }
}
