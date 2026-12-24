import AppKit
import Combine
import SwiftUI

/// Only the Mac explicitly paired with this installation has a local renewal config.
/// The signed helper does Xcode work out of process. Nothing polls the phone between checks.
@MainActor
final class InboxRenewalController: ObservableObject {
    private struct Report: Decodable {
        let checked, expiry, nextCheck: TimeInterval
        let ok: Bool
        let message: String
    }

    private let folder: URL
    private let demo: Bool
    private var paused: URL { folder.appending(path: "paused") }
    private var timer: Timer?
    private var wake: AnyCancellable?
    private var retryAfter = Date.distantPast
    private var notice: NSPanel?
    private let alertKey = "inboxRenewalLastWarning"
    var bell: URL { folder.appending(path: "bell.png") }
    let isConfigured: Bool
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var expiry: Date?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var nextCheck: Date?

    init(root: URL, demo: Bool) {
        self.demo = demo
        folder = root.appending(path: "InboxRenewal", directoryHint: .isDirectory)
        isConfigured = FileManager.default.fileExists(atPath: folder.appending(path: "config.json").path)
        guard isConfigured else { return }
        enabled = !FileManager.default.fileExists(atPath: paused.path)
        loadStatus()
        guard !demo else { return }
        wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedule() }
            }
        schedule()
    }

    func setEnabled(_ on: Bool) {
        guard isConfigured, !demo, !busy, on != enabled else { return }
        do {
            if on {
                try FileManager.default.removeItem(at: paused)
            } else {
                try Data().write(to: paused, options: .atomic)
                dismissWarning()
            }
            enabled = on
            loadStatus()
            schedule()
        } catch {
            status = "Couldn’t save this setting. Check access to A-Worthy Desktop’s data folder."
        }
    }

    private func loadStatus() {
        guard let data = try? Data(contentsOf: folder.appending(path: "status.json")),
              let report = try? JSONDecoder().decode(Report.self, from: data) else {
            status = enabled ? "Waiting for the first check." : "Automatic renewal is off."
            nextCheck = nil
            return
        }
        expiry = Date(timeIntervalSince1970: report.expiry)
        lastCheck = Date(timeIntervalSince1970: report.checked)
        nextCheck = Date(timeIntervalSince1970: report.nextCheck)
        status = enabled ? report.message : "Automatic renewal is off."
        guard enabled, !demo else { return }
        if report.ok {
            dismissWarning()
        } else if report.expiry - Date().timeIntervalSince1970 <= 86_400 {
            warnIfNeeded(report.message)
        }
    }

    private func schedule() {
        timer?.invalidate()
        guard !demo, isConfigured, enabled, !busy else { return }
        let due = max(nextCheck ?? .distantPast, retryAfter)
        if due <= Date.now {
            checkNow()
            return
        }
        let check = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.schedule() }
        }
        check.tolerance = 60
        RunLoop.main.add(check, forMode: .common)
        timer = check
    }

    func checkNow() {
        guard !demo, isConfigured, enabled, !busy else { return }
        timer?.invalidate()
        busy = true
        let previous = lastCheck
        Task {
            let ran = await Task.detached(priority: .utility) { Self.runWorker() }.value
            loadStatus()
            // A damaged/missing helper or a second running instance must never spin.
            if !ran || lastCheck == previous || (nextCheck ?? .distantPast) <= .now {
                retryAfter = .now.addingTimeInterval(7200)
                nextCheck = retryAfter
                status = "Couldn’t run the check. Desktop will retry in two hours."
                warnIfNeeded(status)
            } else {
                retryAfter = .distantPast
            }
            busy = false
            schedule()
        }
    }

    nonisolated private static func runWorker() -> Bool {
        guard let worker = Bundle.main.url(forResource: "inbox_renewal", withExtension: "py") else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", worker.path, "--check"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationReason == .exit && [0, 1].contains(process.terminationStatus)
    }

    // A non-activating reminder works even without macOS notification permission.
    private func warnIfNeeded(_ message: String) {
        if let last = UserDefaults.standard.object(forKey: alertKey) as? Date,
           Date.now.timeIntervalSince(last) < 12 * 3600 { return }
        guard let screen = NSScreen.main else { return }
        UserDefaults.standard.set(Date.now, forKey: alertKey)
        notice?.orderOut(nil)
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "A-Worthy Inbox · iPhone Air"
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        let body = VStack(alignment: .leading, spacing: 12) {
            Text("Inbox needs a renewal").font(.headline)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Text("Desktop will retry automatically.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Dismiss") { [weak panel] in panel?.orderOut(nil) }
                Button("Try again") { [weak panel, weak self] in
                    panel?.orderOut(nil)
                    self?.checkNow()
                }
            }
        }.padding(20).frame(width: 370)
        let view = NSHostingView(rootView: body)
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        panel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - 390, y: screen.visibleFrame.maxY - 90))
        notice = panel
        panel.orderFrontRegardless()
    }

    private func dismissWarning() {
        notice?.orderOut(nil)
        notice = nil
        UserDefaults.standard.removeObject(forKey: alertKey)
    }
}
