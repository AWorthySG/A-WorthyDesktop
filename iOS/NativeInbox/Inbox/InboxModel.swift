import Foundation
import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Test stores can exercise read, dismiss, undo and snooze without posting real alerts.
struct InboxAlerts {
    var schedule: (InboxEntry, TimeInterval) async throws -> Void
    var remove: (Set<UUID>, Bool) -> Void
    var badge: () async -> Void

    static func identifiers(_ ids: Set<UUID>) -> [String] {
        ids.map { Banner.livePrefix + $0.uuidString }
    }

    static let local = InboxAlerts(schedule: { entry, delay in
        try await Delivery.post(Banner(entry), after: delay)
    }, remove: { ids, cancelPending in
        guard !ids.isEmpty else { return }
        let names = identifiers(ids)
        let center = UNUserNotificationCenter.current()
        if cancelPending { center.removePendingNotificationRequests(withIdentifiers: names) }
        center.removeDeliveredNotifications(withIdentifiers: names)
    }, badge: Delivery.updateBadge)
    static let preview = InboxAlerts(schedule: { _, _ in }, remove: { _, _ in }, badge: {})
}

@MainActor final class InboxModel: ObservableObject {
    static let shared = InboxModel(store: .shared, alerts: .local)

    @Published var entries = [InboxEntry]()
    @Published var preferences = InboxPreferences()
    @Published var showSetup = false
    @Published var focus: UUID?
    @Published var problem: String?
    private var latestChange: Task<Void, Never>?
    private let store: InboxStore
    private let alerts: InboxAlerts

    init(store: InboxStore = .shared, alerts: InboxAlerts = .preview) {
        self.store = store
        self.alerts = alerts
    }

    // A sequence of quick taps must not undo a newer receipt or a restore.
    private func change(_ operation: @escaping (InboxStore) async throws -> Void,
                        after: (() -> Void)? = nil) {
        let previous = latestChange
        latestChange = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                try await operation(store)
                entries = try await store.load()
                preferences = try await store.preferences()
                after?()
                await alerts.badge()
            } catch {
                if let current = try? await store.load() { entries = current }
                if let prefs = try? await store.preferences() { preferences = prefs }
                problem = (error as? DeliveryIssue)?.errorDescription ??
                    "Couldn’t update your inbox. Check available storage and try again."
            }
        }
    }

    func refresh() { change { _ in } }
    func toggleSaved(_ e: InboxEntry) { change { try await $0.setSaved(e.id, to: !e.saved) } }
    func toggleVIP(_ e: InboxEntry) { change { try await $0.toggleVIP(e) } }
    func removeVIP(_ key: String) { change { try await $0.removeVIP(key) } }
    func setMode(_ mode: InboxMode) { change { try await $0.setMode(mode) } }

    func toggleRead(_ e: InboxEntry) {
        if e.read { change { try await $0.setRead([e.id], to: false) } }
        else { markRead([e]) }
    }

    func dismiss(_ e: InboxEntry) {
        change { [alerts] store in
            try await store.remove(e.id)
            alerts.remove([e.id], true)
        }
    }

    func restore(_ e: InboxEntry) {
        change { [alerts] store in
            try await store.insert(e)
            if let until = e.snoozedUntil, until > Date() {
                do { try await alerts.schedule(e, max(1, until.timeIntervalSinceNow)) }
                catch {
                    try await store.setSnooze(e.id, until: nil)
                    throw error
                }
            }
        }
    }

    func markRead(_ items: [InboxEntry]) {
        let ids = Set(items.filter { !$0.read }.map(\.id))
        guard !ids.isEmpty else { return }
        change { [alerts] store in
            try await store.setRead(ids, to: true)
            // An explicitly requested future reminder survives marking items read.
            alerts.remove(ids, false)
        }
    }

    func snooze(_ entry: InboxEntry, until: Date?) {
        let id = entry.id
        change { [alerts] store in
            guard let original = try await store.entry(id) else { return }
            guard let until, until > Date() else {
                try await store.setSnooze(id, until: nil)
                alerts.remove([id], true)
                return
            }
            try await store.setSnooze(id, until: until)
            do {
                // Reusing the receipt's opaque ID replaces an existing reminder.
                try await alerts.schedule(original, max(1, until.timeIntervalSinceNow))
            } catch {
                try await store.setSnooze(id, until: original.snoozedUntil)
                throw error
            }
            alerts.remove([id], false)
        }
    }

    func follow(_ id: UUID) {
        showSetup = false
        change({ [alerts] store in
            try await store.setRead([id], to: true)
            alerts.remove([id], false)
        }, after: { [weak self] in
            if self?.entries.contains(where: { $0.id == id }) == true {
                self?.focus = id
            } else {
                self?.problem = "This alert has expired or was dismissed."
            }
        })
    }

    func handle(_ action: InboxAction, id: UUID) async {
        await latestChange?.value
        guard let entry = try? await store.entry(id) else { return }
        switch action {
        case .save: change { try await $0.setSaved(id, to: true) }
        case .read: markRead([entry])
        case .later: snooze(entry, until: Date().addingTimeInterval(15 * 60))
        }
        await latestChange?.value
    }

    func open(_ e: InboxEntry) {
        #if os(iOS)
        UIApplication.shared.open(e.source.openURL, options: [:]) { [weak self] success in
            if success { self?.markRead([e]) }
            else { self?.problem = "Couldn’t open \(e.source.name). Check its A-Worthy shortcut." }
        }
        #elseif os(macOS)
        if NSWorkspace.shared.open(e.source.openURL) { markRead([e]) }
        #endif
    }
}
