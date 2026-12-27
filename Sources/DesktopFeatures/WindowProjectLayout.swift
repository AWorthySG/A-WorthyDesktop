import AppKit
import DesktopCore

/// Store only normalised rectangles, app identifiers and their front-to-back
/// order. Never ask for a window title, document path or screenshot.
struct SavedWindow: Codable, Equatable, Sendable {
    let bundle: String
    let index: Int
    let fractions: CGRect

    init(_ window: DesktopWindow, in area: CGRect) {
        bundle = window.bundle
        index = window.index
        fractions = CGRect(x: (window.frame.minX - area.minX) / area.width,
                           y: (area.maxY - window.frame.maxY) / area.height,
                           width: window.frame.width / area.width, height: window.frame.height / area.height)
    }

    func frame(in area: CGRect) -> CGRect {
        let w = min(area.width, max(160, (fractions.width * area.width).rounded()))
        let h = min(area.height, max(90, (fractions.height * area.height).rounded()))
        let x = max(area.minX, min(area.maxX - w, area.minX + (fractions.minX * area.width).rounded()))
        let y = max(area.minY, min(area.maxY - h, area.maxY - (fractions.minY * area.height).rounded() - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

struct DesktopWindow: Sendable, Equatable {
    let pid: pid_t
    let id: Int
    let bundle: String
    let index: Int
    let frame: CGRect

    static func allIDs() -> Set<Int> {
        let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        return Set((rows ?? []).compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    static func id(pid: pid_t, serverFrame: CGRect) -> Int? {
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return rows.first { row in
            row[kCGWindowOwnerPID as String] as? pid_t == pid && bounds(row)?.matches(serverFrame) == true
        }?[kCGWindowNumber as String] as? Int
    }

    private static func bounds(_ row: [String: Any]) -> CGRect? {
        guard row[kCGWindowLayer as String] as? Int == 0,
              (row[kCGWindowAlpha as String] as? Double ?? 0) > 0,
              let dict = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dict)
    }

    @MainActor static func visible(mainTop: CGFloat, display: CGRect, excluding: Set<String>, draggedID: Int? = nil) -> [Self] {
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var counts = [String: Int]()
        var windows = [Self]()
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let id = row[kCGWindowNumber as String] as? Int, let bounds = bounds(row),
                  bounds.width >= 160, bounds.height >= 90,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  let bundle = app.bundleIdentifier, !excluding.contains(bundle) else { continue }
            let frame = TopBarReveal.screenRect(fromWindowServer: bounds, mainDisplayHeight: mainTop)
            guard display.contains(CGPoint(x: frame.midX, y: frame.midY)) || (id == draggedID && frame.intersects(display)) else { continue }
            windows.append(Self(pid: pid, id: id, bundle: bundle, index: counts[bundle, default: 0], frame: frame))
            counts[bundle, default: 0] += 1
            if windows.count >= 32 { break }
        }
        return windows
    }
}

extension CGRect {
    func matches(_ other: CGRect) -> Bool {
        abs(minX - other.minX) <= 1 && abs(minY - other.minY) <= 1 &&
        abs(width - other.width) <= 1 && abs(height - other.height) <= 1
    }
}

struct WindowArea: Sendable {
    let desktop: Int
    let mainTop: CGFloat
    let area: CGRect
    let display: CGRect

    init?(desktop: Int?, mainTop: CGFloat, display: CGRect, visible: CGRect, launcher: CGRect?) {
        guard let desktop, desktop > 0, !visible.isEmpty else { return nil }
        var area = visible
        if let launcher, launcher.intersects(display) {
            area.size.height = min(area.maxY, launcher.minY - 6) - area.minY
        }
        guard area.size.height >= 90, area.width >= 328 else { return nil }
        self.desktop = desktop
        self.mainTop = mainTop
        self.area = area
        self.display = display
    }

    var halves: [CGRect] {
        let edge = (area.width / 2).rounded(.down) - 4
        let right = area.minX + edge + 8
        return [CGRect(x: area.minX, y: area.minY, width: edge, height: area.height),
                CGRect(x: right, y: area.minY, width: area.maxX - right, height: area.height)]
    }

    /// Existing windows retain their identity even if their stacking order
    /// changes. After an app restart, order is the only available match.
    func restore(_ layout: [SavedWindow], to windows: [DesktopWindow],
                 ids: [Int] = []) -> [(DesktopWindow, CGRect)] {
        var used = Set<Int>()
        var matches: [Int: DesktopWindow] = [:]
        for (i, saved) in layout.enumerated() where ids.indices.contains(i) {
            if let existing = windows.first(where: { $0.id == ids[i] && $0.bundle == saved.bundle }) {
                used.insert(existing.id)
                matches[i] = existing
            }
        }
        return layout.enumerated().compactMap { i, saved in
            guard let window = matches[i] ?? windows.first(where: {
                $0.bundle == saved.bundle && $0.index == saved.index && !used.contains($0.id)
            }) else { return nil }
            used.insert(window.id)
            return (window, saved.frame(in: area))
        }
    }
}
