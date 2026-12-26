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
    var delivered: () async -> Set<UUID> = { [] }

    static func identifiers(_ ids: Set<UUID>, includeReminders: Bool = true) -> [String] {
        let live = ids.map { Banner.livePrefix + $0.uuidString }
        return includeReminders ? live + ids.map { Banner.reminderPrefix + $0.uuidString } : live
    }

    static let local = InboxAlerts(schedule: { entry, delay in
        let prefs = try await InboxStore.shared.preferences()
        try await Delivery.post(Banner(entry, privatePreview: prefs.privacy, reminder: true), after: delay)
    }, remove: { ids, cancelPending in
        guard !ids.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        // Always cancel queued live posts. Only explicit cancellation/dismissal
        // should cancel a future snooze, including one from an earlier build.
        center.removePendingNotificationRequests(withIdentifiers: identifiers(ids, includeReminders: cancelPending))
        center.removeDeliveredNotifications(withIdentifiers: identifiers(ids))
    }, badge: Delivery.updateBadge, delivered: {
        let shown = await UNUserNotificationCenter.current().deliveredNotifications()
        return Set(shown.compactMap { Banner.entryID($0.request.identifier) })
    })
    static let preview = InboxAlerts(schedule: { _, _ in }, remove: { _, _ in }, badge: {})
}

@MainActor final class InboxModel: ObservableObject {
    static let shared = InboxModel(store: .shared, alerts: .local)

    @Published var entries = [InboxEntry]()
    @Published var preferences = InboxPreferences()
    @Published var showSetup = false
    @Published var showBriefing = false
    @Published var briefingLesson = false
    @Published var replyFilterRequested = false
    @Published private(set) var undoReadCount = 0
    private var lastRead: Set<UUID> = []
    private var eraseUndo: Task<Void, Never>?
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

    func becameActive() async {
        // Snapshot iOS first so a newly arriving alert cannot be mistaken for an expired one.
        // Absence from Notification Centre never proves that a message was read.
        let shown = await alerts.delivered()
        change({ _ in }, after: { [weak self] in
            guard let self, !shown.isEmpty else { return }
            let keep = Set(entries.lazy.filter { !$0.read || $0.snoozedUntil != nil }.map(\.id))
            let stale = shown.subtracting(keep)
            if !stale.isEmpty { alerts.remove(stale, false) }
        })
        await latestChange?.value
    }

    func toggleSaved(_ e: InboxEntry) { change { try await $0.setSaved(e.id, to: !e.saved) } }
    func toggleVIP(_ e: InboxEntry) { change { try await $0.toggleVIP(e) } }
    func removeVIP(_ key: String) { change { try await $0.removeVIP(key) } }
    func setMode(_ mode: InboxMode) {
        change { store in
            try await store.setMode(mode)
            try await Self.schedule(store)
        }
    }

    private static func schedule(_ store: InboxStore) async throws {
        guard store === InboxStore.shared else { return }
        guard await SummaryScheduler.shared.refresh() else { throw DeliveryIssue.reminder }
    }

    func startTeaching(minutes: Int) {
        guard minutes == 60 || minutes == 90 else { return }
        change { store in
            let now = Date()
            try await store.editPreferences {
                $0.teachingStarted = now
                $0.teachingUntil = now.addingTimeInterval(Double(minutes) * 60)
            }
            try await Self.schedule(store)
        }
    }

    func endTeaching() {
        change({ store in
            try await store.editPreferences { prefs in
                if prefs.isTeaching() { prefs.teachingUntil = Date() }
            }
            try await Self.schedule(store)
        }, after: { [weak self] in
            self?.briefingLesson = true
            self?.showBriefing = true
        })
    }

    func setBrief(morning: Bool, enabled: Bool) {
        change { store in
            try await store.editPreferences {
                if morning { $0.morningBrief = enabled } else { $0.eveningBrief = enabled }
            }
            try await Self.schedule(store)
        }
    }

    func setPrivacy(_ on: Bool) {
        change { store in
            try await store.editPreferences { $0.privacy = on }
            if on && store === InboxStore.shared { try await Delivery.protectSnoozes() }
        }
    }

    func mutePromotions(until date: Date?) {
        change { try await $0.editPreferences { $0.promotionsMutedUntil = date } }
    }

    func setCategory(_ category: InboxCategory?, for entry: InboxEntry) {
        guard entry.canVIP else { return }
        change { try await $0.editPreferences { $0.categoryRules[entry.conversationKey] = category } }
    }

    func clearCategory(_ key: String) {
        change { try await $0.editPreferences { $0.categoryRules[key] = nil } }
    }

    func mute(_ entry: InboxEntry, until date: Date?) {
        guard entry.canVIP else { return }
        change { try await $0.editPreferences { $0.mutes[entry.conversationKey] = date } }
    }

    func clearMute(_ key: String) {
        change { try await $0.editPreferences { $0.mutes[key] = nil } }
    }

    func toggleReply(_ entry: InboxEntry) {
        change { store in
            guard let current = try await store.entry(entry.id) else { return }
            try await store.setNeedsReply(entry.id, to: !current.needsReply)
            try await Self.schedule(store)
        }
    }

    func markConversationRead(_ entry: InboxEntry) {
        let ids = Set(entries.filter { !$0.read && $0.conversationKey == entry.conversationKey }.map(\.id))
        guard !ids.isEmpty else { return }
        change({ [alerts] store in
            try await store.setRead(ids, to: true)
            alerts.remove(ids, false)
        }, after: { [weak self] in
            self?.eraseUndo?.cancel()
            self?.lastRead = ids
            self?.undoReadCount = ids.count
            self?.eraseUndo = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                self?.undoReadCount = 0
                self?.lastRead.removeAll()
            }
        })
    }

    func undoConversation() {
        let ids = lastRead
        guard !ids.isEmpty else { return }
        eraseUndo?.cancel()
        lastRead.removeAll()
        undoReadCount = 0
        change { try await $0.setRead(ids, to: false) }
    }

    func toggleRead(_ e: InboxEntry) {
        if e.read { change { try await $0.setRead([e.id], to: false) } }
        else { markRead([e]) }
    }

    func dismiss(_ e: InboxEntry) {
        change { [alerts] store in
            try await store.remove(e.id)
            alerts.remove([e.id], true)
            if e.needsReply { try await Self.schedule(store) }
        }
    }

    func restore(_ e: InboxEntry) {
        change { [alerts] store in
            try await store.insert(e)
            if e.needsReply { try await Self.schedule(store) }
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
        // A delivered snooze may belong to an already-read preview.
        let ids = Set(items.map(\.id))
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

    func follow(_ id: UUID) async {
        showSetup = false
        showBriefing = false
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
        await latestChange?.value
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
