import AppKit
import SwiftUI

struct InboxBatchView: View {
    struct Request: Identifiable {
        let id = UUID()
        let files: [InboxFile]
        let folder: URL?
    }

    private enum Naming: String, CaseIterable {
        case prefix = "Add before", suffix = "Add after", number = "Name and number"
    }

    let request: Request
    let submit: (InboxBatch) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var naming = Naming.prefix
    @State private var text = ""
    @State private var plan: InboxBatch?
    @State private var issue = ""
    @State private var hidden = DesktopPrivacy.active

    private var action: InboxBatch.Action? {
        if let folder = request.folder { return .copy(folder) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch naming {
        case .prefix: return .prefix(text)
        case .suffix: return .suffix(text)
        case .number: return .number(text)
        }
    }

    var body: some View {
        Group {
            if hidden { Text("Classroom privacy").padding() }
            else { preview }
        }
        .onReceive(NotificationCenter.default.publisher(for: .desktopPrivacyChanged)) { _ in
            if DesktopPrivacy.active { hidden = true; dismiss() }
        }
    }

    private var preview: some View {
        let files = request.files
        let operation = request.folder == nil ? "Rename" : "Copy"
        let choice = action
        return VStack(alignment: .leading, spacing: 12) {
            Label("\(operation) \(files.count) files", systemImage: request.folder == nil ? "pencil" : "folder.badge.plus")
                .font(TopBarTypography.font(21, weight: 900))
            if let folder = request.folder {
                Text("Copy into " + (folder.path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(2).truncationMode(.middle).help(folder.path)
                Text("The originals stay in their folders. Existing files are protected.").foregroundStyle(.secondary)
            } else {
                Picker("Naming", selection: $naming) {
                    ForEach(Naming.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.pickerStyle(.segmented).labelsHidden()
                TextField(naming == .number ? "Worksheet" : "Text to add, including spaces", text: $text)
                    .textFieldStyle(.roundedBorder)
                Text("Files keep their extensions and stay in their original folders.").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(files.indices, id: \.self) { index in
                        let source = files[index].url
                        let target = try? choice?.target(for: source, index: index)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((source.path as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle).help(source.path)
                            if let target {
                                Label(target.lastPathComponent, systemImage: "arrow.turn.down.right")
                                    .font(TopBarTypography.font(15, weight: 850)).help(target.path)
                            }
                        }
                        Divider()
                    }
                }.padding(10)
            }.frame(minHeight: 150).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            if !issue.isEmpty {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    .lineLimit(3).help(issue)
            } else if choice != nil && (plan == nil || plan?.action != choice) {
                ProgressView("Checking files…").controlSize(.small)
            }
            HStack {
                Text("Undo from Tools after filing.").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("\(operation) \(files.count) files") {
                    guard !DesktopPrivacy.active, let plan, plan.action == choice else { return }
                    dismiss()
                    submit(plan)
                }.buttonStyle(.borderedProminent).disabled(plan == nil || plan?.action != choice)
            }
        }
        .font(TopBarTypography.font(14, weight: 750))
        .padding(20)
        .frame(width: 618, height: 480)
        .task(id: choice) {
            plan = nil
            issue = ""
            guard let choice else { return }
            do {
                try await Task.sleep(for: .milliseconds(180))
                let worker = Task.detached(priority: .utility) { try InboxBatch(files, action: choice) }
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, !DesktopPrivacy.active else { return }
                plan = result
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
