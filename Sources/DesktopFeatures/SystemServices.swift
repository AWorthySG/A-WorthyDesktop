import AppKit
import Carbon.HIToolbox
import DesktopCore
import EventKit
import ServiceManagement
import UserNotifications

/// Registers one system-wide key combination, such as the launcher's, that works from any app.
/// Uses the Carbon hot key API, which needs no Accessibility permission. Each instance has its own
/// identifier and only answers its own key combination.
@MainActor
final class GlobalHotkey {
    enum Failure: LocalizedError {
        case unavailable(LauncherHotkey)
        case taken(String)

        var errorDescription: String? {
            switch self {
            case .unavailable(let hotkey):
                "\(hotkey.label) is already used by macOS or another app. Choose a different launcher shortcut."
            case .taken(let label):
                "\(label) is already used by macOS or another app."
            }
        }
    }

    private static let signature: OSType = 0x4157_5448 // "AWTH"
    private let identifier: UInt32
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var registered: LauncherHotkey?
    private var registeredKey: (code: UInt32, modifiers: UInt32)?
    private var action: (() -> Void)?

    init(identifier: UInt32 = 1) {
        self.identifier = identifier
    }

    func register(_ hotkey: LauncherHotkey, action: @escaping () -> Void) throws {
        guard registered != hotkey else {
            self.action = action
            return
        }
        do {
            try register(keyCode: hotkey.keyCode, modifiers: hotkey.carbonModifiers, label: hotkey.label, action: action)
        } catch {
            throw Failure.unavailable(hotkey)
        }
        registered = hotkey
    }

    func register(keyCode: UInt32, modifiers: UInt32, label: String, action: @escaping () -> Void) throws {
        self.action = action
        if let key = registeredKey, key.code == keyCode, key.modifiers == modifiers { return }
        unregister()
        try installHandler(label: label)
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: identifier)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { throw Failure.taken(label) }
        hotKey = reference
        registeredKey = (keyCode, modifiers)
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        registered = nil
        registeredKey = nil
    }

    private func installHandler(label: String) throws {
        guard handler == nil else { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        // The application event target delivers hot key events on the main thread. Every handler sees every
        // hot key, so each passes on the ones that are not its own.
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let owner = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
            guard read == noErr, pressed.signature == GlobalHotkey.signature,
                  MainActor.assumeIsolated({ pressed.id == owner.identifier }) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { owner.action?() }
            return noErr
        }, 1, &event, context, &handler)
        guard status == noErr else { throw Failure.taken(label) }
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

/// Reads today's calendar events and open reminders. The only write is a reminder the user adds from the launcher.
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

    enum ReminderFailure: LocalizedError {
        case noAccess, noList

        var errorDescription: String? {
            switch self {
            case .noAccess: "Allow A-Worthy Desktop to use Reminders in System Settings › Privacy & Security, then try again."
            case .noList: "Reminders has no default list. Choose one in the Reminders app."
            }
        }
    }

    /// Adds a reminder to the default Reminders list, with an alert at its due time.
    func addReminder(_ reminder: QuickReminder) throws {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { requestAccess() }
            throw ReminderFailure.noAccess
        }
        guard let list = store.defaultCalendarForNewReminders() else { throw ReminderFailure.noList }
        let item = EKReminder(eventStore: store)
        item.title = reminder.title
        item.calendar = list
        if let due = reminder.due {
            item.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            item.addAlarm(EKAlarm(absoluteDate: due))
        }
        try store.save(item, commit: true)
        refresh()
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
                AgendaEvent(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                            joinURL: LessonLink.find(in: [$0.url?.absoluteString, $0.location, $0.notes]))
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

/// Posts lesson-start notifications with Join and Open Folder buttons, and opens what the user picks.
@MainActor
final class LessonNotifier: NSObject, UNUserNotificationCenterDelegate {
    private static let category = "aworthy.lesson"
    private static let join = "aworthy.lesson.join"
    private static let folder = "aworthy.lesson.folder"

    private var center: UNUserNotificationCenter? {
        // The notification centre needs an app bundle; tests and command-line runs have none.
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func prepare() {
        guard let center else { return }
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [UNNotificationAction(identifier: Self.join, title: "Join", options: [.foreground]),
                      UNNotificationAction(identifier: Self.folder, title: "Open Lesson Folder", options: [.foreground])],
            intentIdentifiers: []
        )])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(_ event: AgendaEvent, folder: URL?) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = DesktopPrivacy.active ? "Next lesson" : event.title
        content.body = "Starts at " + event.start.formatted(date: .omitted, time: .shortened)
            + (event.joinURL == nil ? "" : ". Choose Join to open the lesson link.")
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = ["join": event.joinURL?.absoluteString ?? "", "folder": folder?.path ?? ""]
        center.add(UNNotificationRequest(identifier: event.occurrenceKey, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let join = (info["join"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        let folder = (info["folder"] as? String).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let target: URL? = switch response.actionIdentifier {
        case Self.join: join
        case Self.folder: folder
        case UNNotificationDefaultActionIdentifier: join ?? folder
        default: nil
        }
        guard let target, target.isFileURL || LessonLink.isLesson(target) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(target) }
    }
}
