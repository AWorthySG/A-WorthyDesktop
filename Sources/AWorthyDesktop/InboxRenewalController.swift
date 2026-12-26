import AppKit
import Combine
import DesktopFeatures
import SwiftUI

/// The optional LaunchAgent and this controller use the same private records and worker lock.
@MainActor
final class InboxRenewalController: ObservableObject {
    private struct Report: Decodable {
        let checked, expiry, nextCheck: TimeInterval
        let ok: Bool
        let message: String
        let status: String?
        let reachable: Bool?
        let reachabilityChecked, lastReachable, lastSuccess: TimeInterval?
    }

    let indicator = InboxRenewalIndicator()
    private let folder: URL
    private let demo: Bool
    private var paused: URL { folder.appending(path: "paused") }
    private var timer: Timer?
    private var files: DispatchSourceFileSystemObject?
    private var wake: AnyCancellable?
    private var retryAfter = Date.distantPast
    @Published var urgentAlerts = UserDefaults.standard.bool(forKey: "ShowInboxRenewalPanel") {
        didSet {
            UserDefaults.standard.set(urgentAlerts, forKey: "ShowInboxRenewalPanel")
            if !urgentAlerts { dismissWarning() }
        }
    }
    private var notice: NSPanel?
    private let alertKey = "inboxRenewalLastWarning"
    private var report: Report?
    private var probing = false
    private var lastProbe = Date.distantPast
    var bell: URL { folder.appending(path: "bell.png") }
    let isConfigured: Bool
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var background = false
    @Published private(set) var installing = false
    @Published private(set) var serviceError = false
    @Published private(set) var status = ""
    @Published private(set) var expiry: Date?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var nextCheck: Date?

    init(root: URL, demo: Bool) {
        self.demo = demo
        folder = root.appending(path: "InboxRenewal", directoryHint: .isDirectory)
        isConfigured = FileManager.default.fileExists(atPath: folder.appending(path: "config.json").path)
        guard isConfigured else { return }
        loadStatus()
        guard !demo else { return }
        // Watch the directory because the worker replaces the file atomically.
        let fd = open(folder.path, O_EVTONLY | O_CLOEXEC)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in
                Task { @MainActor in
                    self?.loadStatus()
                    self?.schedule()
                }
            }
            source.setCancelHandler { close(fd) }
            files = source
            source.resume()
        }
        wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.loadStatus()
                    self?.schedule()
                    self?.refreshService()
                }
            }
        refreshService()
        schedule()
    }

    func refreshService(install: Bool = false) {
        guard !demo, isConfigured, !installing else { return }
        installing = true
        Task {
            let result = await Task.detached(priority: .utility) {
                Self.run("inbox_service", install ? "--install" : "--refresh")
            }.value
            background = result == 0
            serviceError = install && !background
            installing = false
            publish()
        }
    }

    func setEnabled(_ on: Bool) {
        guard isConfigured, !demo, !busy, on != enabled else { return }
        do {
            if on {
                try FileManager.default.removeItem(at: paused)
                retryAfter = .distantPast
            } else {
                try Data().write(to: paused, options: .atomic)
                dismissWarning()
            }
            loadStatus()
            schedule()
        } catch {
            status = "Couldn’t save this setting. Check access to A-Worthy Desktop’s data folder."
            publish()
        }
    }

    private func publish() {
        let state: InboxRenewalIndicator.State
        if !enabled { state = .paused }
        else if let report {
            if report.expiry <= Date.now.timeIntervalSince1970 { state = .attention }
            else if report.ok { state = .healthy }
            else if report.status == "waiting" { state = .waiting }
            else { state = .attention }
        } else { state = .unknown }
        let fresh = (report?.reachabilityChecked ?? 0) >= Date.now.timeIntervalSince1970 - 120
        let seen = report?.lastReachable ?? report?.lastSuccess ?? (report?.ok == true ? report?.checked : nil)
        indicator.snapshot = .init(state: state, message: status, expiry: expiry, checked: lastCheck,
            nextCheck: enabled ? nextCheck : nil, reachable: fresh ? report?.reachable : nil,
            lastSeen: seen.map(Date.init(timeIntervalSince1970:)), busy: busy || probing)
    }

    private func loadStatus() {
        defer { publish() }
        enabled = !FileManager.default.fileExists(atPath: paused.path)
        guard let data = try? Data(contentsOf: folder.appending(path: "status.json")),
              let latest = try? JSONDecoder().decode(Report.self, from: data) else {
            status = enabled ? "Waiting for the first check." : "Automatic renewal is off."
            report = nil
            expiry = nil
            lastCheck = nil
            nextCheck = nil
            return
        }
        if latest.checked != report?.checked { retryAfter = .distantPast }
        report = latest
        expiry = Date(timeIntervalSince1970: latest.expiry)
        lastCheck = Date(timeIntervalSince1970: latest.checked)
        nextCheck = Date(timeIntervalSince1970: latest.nextCheck)
        status = enabled ? latest.message : "Automatic renewal is off."
        guard enabled, !demo else { return }
        if latest.ok {
            if notice != nil || UserDefaults.standard.object(forKey: alertKey) != nil { dismissWarning() }
        } else if latest.expiry - Date().timeIntervalSince1970 <= 86_400 {
            warnIfNeeded(latest.message)
        }
    }

    private func schedule() {
        timer?.invalidate()
        guard !demo, isConfigured, enabled, !busy, !probing else { return }
        let due = max(nextCheck ?? .distantPast, retryAfter)
        if due <= Date.now {
            checkNow()
            return
        }
        let check = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.loadStatus()
                self?.schedule()
            }
        }
        check.tolerance = 60
        RunLoop.main.add(check, forMode: .common)
        timer = check
    }

    func probe() {
        guard !demo, isConfigured, enabled, !busy, !probing else { return }
        loadStatus()
        guard Date.now.timeIntervalSince(lastProbe) > 30 else { return }
        lastProbe = Date.now
        probing = true
        publish()
        Task {
            _ = await Task.detached(priority: .utility) { Self.run("inbox_renewal", "--probe") }.value
            probing = false
            loadStatus()
            schedule()
        }
    }

    func checkNow() {
        guard !demo, isConfigured, enabled, !busy, !probing else { return }
        timer?.invalidate()
        busy = true
        publish()
        let previous = lastCheck
        Task {
            let code = await Task.detached(priority: .utility) { Self.run("inbox_renewal", "--check") }.value
            loadStatus()
            if code == 2 {
                // A concurrent agent holds the lock. Its next status write reschedules us.
                retryAfter = .now.addingTimeInterval(120)
                status = "A background check is in progress."
            } else if ![0, 1].contains(code) || lastCheck == previous || (nextCheck ?? .distantPast) <= .now {
                retryAfter = .now.addingTimeInterval(7200)
                nextCheck = retryAfter
                status = "Couldn’t run the check. Desktop will retry in two hours."
                if enabled, let expiry, expiry.timeIntervalSinceNow < 86_400 { warnIfNeeded(status) }
            }
            busy = false
            publish()
            schedule()
        }
    }

    nonisolated private static func run(_ name: String, _ action: String) -> Int32 {
        guard let worker = Bundle.main.url(forResource: name, withExtension: "py") else { return -1 }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", worker.path, action]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationReason == .exit ? process.terminationStatus : -1
    }

    // A non-activating reminder works even without macOS notification permission.
    private func warnIfNeeded(_ message: String) {
        guard urgentAlerts, !ClassroomControls.isActive else { return }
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
