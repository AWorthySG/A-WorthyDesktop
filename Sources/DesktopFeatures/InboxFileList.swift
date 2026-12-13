import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Let the native table own both selection and the drag gesture. Each row
/// supplies its own file writer, including when dragging a multiple selection.
struct InboxFileList: NSViewRepresentable {
    let files: [InboxFile]
    @Binding var selection: Set<URL>
    let model: InboxPresentation
    let photos: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let table = FileTable()
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.rowHeight = 56
        table.allowsMultipleSelection = true
        table.verticalMotionCanBeginDrag = true
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("File"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.dataSource = table
        table.delegate = table
        table.target = table
        table.doubleAction = #selector(FileTable.openFile)
        table.setAccessibilityLabel("Shitbox files")
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? FileTable else { return }
        table.model = model
        table.selectionChanged = { selection = $0 }
        table.update(files, selection: selection, photos: photos)
    }

    final class FileTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
        fileprivate weak var model: InboxPresentation?
        fileprivate var selectionChanged: ((Set<URL>) -> Void)?
        private var files: [InboxFile] = []
        private var updating = false
        private var photos = false

        func update(_ items: [InboxFile], selection: Set<URL>, photos: Bool) {
            updating = true
            defer { updating = false }
            if files != items || self.photos != photos {
                self.photos = photos
                rowHeight = photos ? 78 : 56
                files = items
                reloadData()
            }
            let rows = IndexSet(files.indices.filter { selection.contains(files[$0].url) })
            if rows != selectedRowIndexes { selectRowIndexes(rows, byExtendingSelection: false) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { files.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier(photos ? "PhotoFile" : "InboxFile")
            let cell = makeView(withIdentifier: id, owner: self) as? FileCell ?? FileCell()
            cell.identifier = id
            cell.configure(files[row], photos: photos)
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating else { return }
            selectionChanged?(Set(selectedRowIndexes.map { files[$0].url }))
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard files.indices.contains(row), model?.working != true else { return nil }
            guard let writer = InboxDrag.writer(for: files[row].url) else {
                model?.dragUnavailable()
                return nil
            }
            return writer
        }

        private var single: InboxFile? {
            selectedRowIndexes.count == 1 && files.indices.contains(selectedRow) ? files[selectedRow] : nil
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76 { openFile() }
            else { super.keyDown(with: event) }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let index = row(at: convert(event.locationInWindow, from: nil))
            guard files.indices.contains(index) else { return nil }
            if !isRowSelected(index) { selectRowIndexes([index], byExtendingSelection: false) }
            let menu = NSMenu()
            if single != nil {
                menu.addItem(withTitle: "Open", action: #selector(openFile), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Copy", action: #selector(copyFile), keyEquivalent: "").target = self
            }
            menu.addItem(withTitle: "Show in Finder", action: #selector(revealFiles), keyEquivalent: "").target = self
            return menu
        }

        @objc fileprivate func openFile() { if let single { model?.open(single) } }
        @objc private func copyFile() { if let single { model?.copy(single) } }
        @objc private func revealFiles() {
            NSWorkspace.shared.activateFileViewerSelecting(selectedRowIndexes.map { files[$0].url })
        }
    }
}

private final class FileCell: NSTableCellView {
    private let detail = NSTextField(labelWithString: "")

    private var thumbnail: Task<Void, Never>?

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail?.cancel()
        imageView?.image = nil
    }

    func configure(_ file: InboxFile, photos: Bool) {
        thumbnail?.cancel()
        if textField == nil {
            let icon = NSImageView()
            icon.imageScaling = .scaleProportionallyUpOrDown
            let name = NSTextField(labelWithString: "")
            name.font = TopBarTypography.native(15, weight: 800)
            detail.font = TopBarTypography.native(12, weight: 700)
            detail.textColor = .secondaryLabelColor
            for label in [name, detail] {
                label.lineBreakMode = .byTruncatingMiddle
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
            let labels = NSStackView(views: [name, detail])
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 2
            for subview in [icon, labels] {
                subview.translatesAutoresizingMaskIntoConstraints = false
                addSubview(subview)
            }
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: photos ? 62 : 33), icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
                labels.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                labels.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
            imageView = icon
            textField = name
        }
        imageView?.image = NSWorkspace.shared.icon(for: UTType(filenameExtension: file.url.pathExtension) ?? .data)
        textField?.stringValue = file.name
        let folder = file.relativeFolder.isEmpty ? "" : "  ·  " + file.relativeFolder
        let source = file.cloudOnly ? "iCloud" : file.source.rawValue
        detail.stringValue = source + folder + "  ·  " + file.date.formatted(.dateTime.day().month().hour().minute())
        toolTip = file.url.path
        guard photos, !file.cloudOnly else { return }
        // Only visible photo rows request a small thumbnail. Keep the file icon on failure.
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        thumbnail = Task { [weak self] in
            let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 62, height: 62),
                                                       scale: scale, representationTypes: .thumbnail)
            guard let preview = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  !Task.isCancelled else { return }
            self?.imageView?.image = preview.nsImage
        }
    }
}
