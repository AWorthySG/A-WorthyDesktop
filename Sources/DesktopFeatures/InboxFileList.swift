import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Let the native table own both selection and the drag gesture. Each row
/// supplies its own file writer, including when dragging a multiple selection.
struct InboxFileList: NSViewRepresentable {
    let rows: [InboxListing.Row]
    @Binding var selection: Set<URL>
    let model: InboxPresentation
    let photos: Bool
    let grouped: Bool
    let dark: Bool
    let toggle: (InboxListing.Key) -> Void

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
        table.toggle = toggle
        table.update(rows, selection: selection, photos: photos, grouped: grouped, dark: dark)
    }

    final class FileTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
        fileprivate weak var model: InboxPresentation?
        fileprivate var selectionChanged: ((Set<URL>) -> Void)?
        fileprivate var toggle: ((InboxListing.Key) -> Void)?
        private var rows: [InboxListing.Row] = []
        private var grouped = false
        private var dark = false
        private var updating = false
        private var photos = false

        func update(_ items: [InboxListing.Row], selection: Set<URL>, photos: Bool, grouped: Bool, dark: Bool) {
            updating = true
            defer { updating = false }
            if rows != items || self.photos != photos || self.grouped != grouped || self.dark != dark {
                let resetPosition = self.grouped != grouped || (grouped && rows.first?.groupKey != items.first?.groupKey)
                self.photos = photos
                self.grouped = grouped
                self.dark = dark
                rows = items
                reloadData()
                if resetPosition && !items.isEmpty { scrollRowToVisible(0) }
            }
            let selected = IndexSet(rows.indices.filter { index in
                guard let file = rows[index].file else { return false }
                return selection.contains(file.url)
            })
            if selected != selectedRowIndexes { selectRowIndexes(selected, byExtendingSelection: false) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            switch rows[row] {
            case .header(let header): return header.key.day == nil ? 60 : 40
            case .file: return photos ? 78 : 56
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            rows[row].file != nil
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            if case .header(let header) = rows[row] {
                let id = NSUserInterfaceItemIdentifier("ClaudeHeader")
                let content = ClaudeHeader(header: header, dark: dark) { [weak self] in self?.toggle?(header.key) }
                if let view = makeView(withIdentifier: id, owner: self) as? NSHostingView<ClaudeHeader> {
                    view.rootView = content
                    return view
                }
                let view = NSHostingView(rootView: content)
                view.identifier = id
                view.sizingOptions = []
                return view
            }
            guard let file = rows[row].file else { return nil }
            let id = NSUserInterfaceItemIdentifier(photos ? "PhotoFile" : grouped ? "ClaudeFile" : "InboxFile")
            let cell = makeView(withIdentifier: id, owner: self) as? FileCell ?? FileCell()
            cell.identifier = id
            cell.configure(file, photos: photos, grouped: grouped)
            return cell
        }

        private func file(at row: Int) -> InboxFile? {
            rows.indices.contains(row) ? rows[row].file : nil
        }

        private var selectedFiles: [InboxFile] { selectedRowIndexes.compactMap { file(at: $0) } }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating else { return }
            selectionChanged?(Set(selectedFiles.map(\.url)))
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard let file = file(at: row), model?.working != true else { return nil }
            guard let writer = InboxDrag.writer(for: file.url) else {
                model?.dragUnavailable()
                return nil
            }
            return writer
        }

        private var single: InboxFile? {
            selectedRowIndexes.count == 1 ? file(at: selectedRow) : nil
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76 { openFile() }
            else { super.keyDown(with: event) }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let index = row(at: convert(event.locationInWindow, from: nil))
            guard file(at: index) != nil else { return nil }
            if !isRowSelected(index) { selectRowIndexes([index], byExtendingSelection: false) }
            let menu = NSMenu()
            if single != nil {
                menu.addItem(withTitle: "Open", action: #selector(openFile), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Copy", action: #selector(copyFile), keyEquivalent: "").target = self
            }
            if let model {
                if !selectedFiles.contains(where: { $0.url.hasDirectoryPath }) {
                    let allOnShelf = selectedFiles.allSatisfy(model.tools.shelf.contains)
                    menu.addItem(withTitle: allOnShelf ? "Remove from Shelf" : "Add to Shelf",
                                 action: #selector(toggleShelf), keyEquivalent: "").target = self
                }
                let pinned = selectedFiles.allSatisfy(model.tools.favourites.contains)
                menu.addItem(withTitle: pinned ? "Unpin from Favourites" : "Pin to Favourites",
                             action: #selector(togglePins), keyEquivalent: "").target = self
            }
            menu.addItem(withTitle: "Show in Finder", action: #selector(revealFiles), keyEquivalent: "").target = self
            return menu
        }

        @objc private func toggleShelf() {
            guard let model, !DesktopPrivacy.active else { return }
            let files = selectedFiles
            if files.allSatisfy(model.tools.shelf.contains) { model.tools.shelf.remove(files) }
            else { model.tools.shelf.add(files) }
        }

        @objc private func togglePins() {
            guard let model, !DesktopPrivacy.active else { return }
            let files = selectedFiles
            model.tools.updatePins(files, remove: files.allSatisfy(model.tools.favourites.contains))
        }

        @objc fileprivate func openFile() { if let single { model?.open(single) } }
        @objc private func copyFile() { if let single { model?.copy(single) } }
        @objc private func revealFiles() {
            NSWorkspace.shared.activateFileViewerSelecting(selectedFiles.map(\.url))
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

    func configure(_ file: InboxFile, photos: Bool, grouped: Bool) {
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
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: grouped ? 34 : 6),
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
        if file.url.hasDirectoryPath || (file.date == .distantPast && file.source == .all) {
            imageView?.image = NSWorkspace.shared.icon(for: file.url.hasDirectoryPath ? .folder : .data)
            detail.stringValue = (file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        } else if grouped {
            let location = file.cloudOnly ? "In iCloud" : "On this Mac"
            let type = file.url.pathExtension.uppercased()
            detail.stringValue = [type, location].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            if file.date != .distantPast {
                detail.stringValue += "  ·  " + file.date.formatted(.dateTime.day().month().hour().minute())
            }
        } else {
            let folder = file.relativeFolder.isEmpty ? "" : "  ·  " + file.relativeFolder
            let source = file.cloudOnly ? "iCloud" : file.source.rawValue
            detail.stringValue = source + folder + "  ·  " + file.date.formatted(.dateTime.day().month().hour().minute())
        }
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

private struct ClaudeHeader: View {
    let header: InboxListing.Header
    let dark: Bool
    let open: () -> Void

    var body: some View {
        let isDay = header.key.day != nil
        let title = header.key.day ?? header.key.subject
        let style = header.tint.rowStyle(dark: dark)
        let wash = LinearGradient(colors: [style.start.color, style.end.color],
                                  startPoint: .leading, endPoint: .trailing)
        let inset = dark ? Color.black.opacity(0.18) : Color.white.opacity(0.65)
        let shape = RoundedRectangle(cornerRadius: isDay ? 8 : 11)
        Button(action: open) {
            HStack(spacing: 9) {
                Image(systemName: header.expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .bold)).frame(width: 12)
                Image(systemName: header.key.versionFolder != nil ? "doc.on.doc.fill" : isDay ? "calendar" : "folder.fill")
                    .font(.system(size: isDay ? 15 : 19, weight: .semibold))
                    .foregroundStyle(isDay ? style.label.color : style.folder.color)
                    .frame(width: isDay ? 19 : 34, height: isDay ? 23 : 34)
                    .background(isDay ? Color.clear : inset, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(TopBarTypography.font(isDay ? 14 : 16, weight: 900)).lineLimit(1)
                    if let latest = header.latest {
                        Text(latest).font(TopBarTypography.font(12, weight: 720))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                Text(header.count, format: .number)
                    .font(TopBarTypography.font(13, weight: 900))
                    .padding(.horizontal, 9).padding(.vertical, 2)
                    .background(inset, in: Capsule())
            }
            .foregroundStyle(style.label.color)
            .padding(.leading, 8).padding(.trailing, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(wash, in: shape)
            .overlay(shape.strokeBorder(style.folder.color.opacity(header.expanded ? 0.45 : 0.16)))
            .padding(.leading, isDay ? 20 : 0)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .colorScheme(dark ? .dark : .light)
        .accessibilityLabel(title)
        .accessibilityValue((header.expanded ? "Expanded" : "Collapsed") + ", \(header.count) files")
    }
}
