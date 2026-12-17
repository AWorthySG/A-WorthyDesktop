import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor final class InboxModel: ObservableObject {
    static let shared = InboxModel()

    @Published var entries = [InboxEntry]()
    @Published var showSetup = false
    @Published var focus: UUID?
    @Published var problem: String?
    private var latestChange: Task<Void, Never>?
    private let store: InboxStore

    init(store: InboxStore = .shared) {
        self.store = store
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
                after?()
            } catch {
                problem = "Couldn’t update your inbox. Check available storage and try again."
            }
        }
    }

    func refresh() { change { _ in } }
    func toggleRead(_ e: InboxEntry) { change { try await $0.setRead([e.id], to: !e.read) } }
    func toggleSaved(_ e: InboxEntry) { change { try await $0.setSaved(e.id, to: !e.saved) } }
    func dismiss(_ e: InboxEntry) { change { try await $0.remove(e.id) } }
    func restore(_ e: InboxEntry) { change { try await $0.insert(e) } }

    func markRead(_ items: [InboxEntry]) {
        let ids = Set(items.filter { !$0.read }.map(\.id))
        if !ids.isEmpty { change { try await $0.setRead(ids, to: true) } }
    }

    func follow(_ id: UUID) {
        showSetup = false
        change({ try await $0.setRead([id], to: true) }, after: { [weak self] in
            if self?.entries.contains(where: { $0.id == id }) == true {
                self?.focus = id
            } else {
                self?.problem = "This alert has expired or was dismissed."
            }
        })
    }

    func open(_ e: InboxEntry) {
        markRead([e])
        #if os(iOS)
        UIApplication.shared.open(e.source.openURL, options: [:]) { [weak self] success in
            if !success {
                self?.problem = "Couldn’t open \(e.source.name). Check its A-Worthy shortcut."
            }
        }
        #elseif os(macOS)
        NSWorkspace.shared.open(e.source.openURL)
        #endif
    }
}
