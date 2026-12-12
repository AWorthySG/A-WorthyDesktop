import AppKit
import SwiftUI

/// Speak Finder's file-URL pasteboard format, one writer per original. The private
/// marker also lets our own Dock distinguish these from ordinary move operations.
@MainActor
enum InboxDrag {
    static let marker = NSPasteboard.PasteboardType("sg.aworthy.desktop.inbox-file")

    static func writer(for url: URL) -> NSPasteboardItem? {
        let manager = FileManager.default
        guard url.isFileURL, (url.host ?? "").isEmpty,
              let info = try? manager.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular,
              manager.isReadableFile(atPath: url.path) else { return nil }
        let item = NSPasteboardItem()
        guard item.setString(url.absoluteString, forType: .fileURL),
              item.setString("copy", forType: marker) else { return nil }
        return item
    }
}

/// A separate grip keeps scrolling, zoom and text selection in Quick Look intact.
struct InboxDragHandle: NSViewRepresentable {
    let files: [InboxFile]
    let unavailable: () -> Void

    func makeNSView(context: Context) -> Grip { Grip() }

    func updateNSView(_ view: Grip, context: Context) {
        view.files = files
        view.unavailable = unavailable
    }

    final class Grip: NSView, NSDraggingSource {
        var files: [InboxFile] = []
        var unavailable: (() -> Void)?
        private var start: NSPoint?

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
        override func mouseUp(with event: NSEvent) { start = nil }
        override func mouseDragged(with event: NSEvent) {
            let point = event.locationInWindow
            guard let start, hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
            self.start = nil
            let anchor = convert(point, from: nil)
            var items: [NSDraggingItem] = []
            for file in files {
                guard let writer = InboxDrag.writer(for: file.url) else { unavailable?(); return }
                let item = NSDraggingItem(pasteboardWriter: writer)
                item.setDraggingFrame(NSRect(x: anchor.x - 20, y: anchor.y - 20, width: 40, height: 40),
                                      contents: NSWorkspace.shared.icon(forFile: file.url.path))
                items.append(item)
            }
            guard !items.isEmpty else { return }
            beginDraggingSession(with: items, event: event, source: self).draggingFormation = .stack
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}
