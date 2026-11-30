import AppKit
import Carbon.HIToolbox
import DesktopCore
import EventKit
import ServiceManagement

/// Registers one system-wide key combination that opens the launcher from any app.
/// Uses the Carbon hot key API, which needs no Accessibility permission.
@MainActor
final class GlobalHotkey {
    enum Failure: LocalizedError {
        case unavailable(LauncherHotkey)

        var errorDescription: String? {
            switch self {
            case .unavailable(let hotkey):
                "\(hotkey.label) is already used by macOS or another app. Choose a different launcher shortcut."
            }
        }
    }

    private static let signature: OSType = 0x4157_5448 // "AWTH"
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var registered: LauncherHotkey?
    private var action: (() -> Void)?

    func register(_ hotkey: LauncherHotkey, action: @escaping () -> Void) throws {
        self.action = action
        guard registered != hotkey else { return }
        unregister()
        try installHandler(for: hotkey)
        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(hotkey.keyCode, hotkey.carbonModifiers, identifier,
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { throw Failure.unavailable(hotkey) }
        hotKey = reference
        registered = hotkey
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        registered = nil
    }

    private func installHandler(for hotkey: LauncherHotkey) throws {
        guard handler == nil else { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        // The application event target delivers hot key events on the main thread.
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.action?() }
            return noErr
        }, 1, &event, context, &handler)
        guard status == noErr else { throw Failure.unavailable(hotkey) }
    }
}

/// Opens A-Worthy Desktop when the user logs in, through the macOS Login Items list.
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func set(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        switch (enabled, service.status) {
        case (true, .enabled), (false, .notRegistered), (false, .notFound): return
        case (true, _): try service.register()
        case (false, _): try service.unregister()
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

public enum AgendaAccess: Equatable, Sendable { case notRequested, granted, denied }

/// Reads today's calendar events and open reminders. Nothing is written to Calendar or Reminders.
@MainActor
final class AgendaProvider: ObservableObject {
    typealias Access = AgendaAccess

    @Published private(set) var snapshot = AgendaSnapshot()
    @Published private(set) var access: Access = .notRequested
    var onChange: ((AgendaSnapshot) -> Void)?

    private let store = EKEventStore()
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var running = false

    init() {
        access = Self.currentAccess()
    }

    func start() {
        guard !running else { return }
        running = true
        if access == .notRequested { requestAccess() }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        snapshot = AgendaSnapshot()
        onChange?(snapshot)
    }

    func requestAccess() {
        // @Sendable keeps these EventKit callbacks off the main actor; EventKit calls them on its own queue.
        store.requestFullAccessToEvents { @Sendable [weak self] _, _ in
            Task { @MainActor in
                self?.store.requestFullAccessToReminders { @Sendable _, _ in
                    Task { @MainActor in
                        self?.access = Self.currentAccess()
                        self?.refresh()
                    }
                }
            }
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func refresh() {
        guard running else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        var events: [AgendaEvent] = []
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            events = store.events(matching: predicate).map {
                AgendaEvent(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay)
            }
        }
        publish(events: events, tasks: snapshot.tasks)
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            publish(events: events, tasks: [])
            return
        }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { @Sendable [weak self, events] reminders in
            let all = (reminders ?? []).map { reminder in
                let components = reminder.dueDateComponents
                return AgendaTask(title: reminder.title ?? "Reminder",
                                  due: components.flatMap { Calendar.current.date(from: $0) },
                                  allDay: components.map { $0.hour == nil })
            }
            // Keep only what the Today list can show, so the shared file stays small.
            let tasks = AgendaSnapshot(tasks: all).todayTasks(at: Date(), limit: 10)
            Task { @MainActor in self?.publish(events: events, tasks: tasks) }
        }
    }

    private func publish(events: [AgendaEvent], tasks: [AgendaTask]) {
        guard running else { return }
        let next = AgendaSnapshot(events: events, tasks: tasks)
        guard next.events != snapshot.events || next.tasks != snapshot.tasks else { return }
        snapshot = next
        onChange?(next)
    }

    private static func currentAccess() -> Access {
        let statuses = [EKEventStore.authorizationStatus(for: .event), EKEventStore.authorizationStatus(for: .reminder)]
        if statuses.contains(.fullAccess) { return .granted }
        if statuses.allSatisfy({ $0 == .notDetermined }) { return .notRequested }
        return .denied
    }
}
