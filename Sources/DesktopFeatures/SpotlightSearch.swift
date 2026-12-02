import AppKit
import CoreServices
import DesktopCore
import Quartz
import SwiftUI

/// One file, folder or app found in the Spotlight index.
struct SpotlightHit: Identifiable, Equatable {
    let url: URL
    let name: String
    let category: SpotlightCategory
    let score: Double
    var id: String { url.path }
}

/// What the search knows about how it is used, for ranking.
struct SearchContext {
    var learned = LearnedChoices()
    /// Paths of the student folders location and each student folder.
    var studentRoots: [String] = []
    /// The current lesson's student folder, ranked first.
    var lessonFolder: String?
}

/// Runs the same index query as macOS Spotlight: file and app names, plus words inside documents.
@MainActor
final class SpotlightSearcher: ObservableObject {
    @Published private(set) var hits: [SpotlightHit] = []
    @Published private(set) var definition: (word: String, text: String)?
    @Published private(set) var searching = false

    /// How many results to rank; the index can return thousands for a short query.
    static let candidateLimit = 1500
    static let resultLimit = 40
    /// Folders inside ~/Library that hold the user's own files.
    static let cloudFolders = ["/Library/Mobile Documents/", "/Library/CloudStorage/"]

    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?
    private var text = ""
    private var context = SearchContext()

    func search(_ input: String, context: SearchContext = SearchContext()) {
        self.context = context
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != text else { return }
        // Results for a different search would mislead; results for a shorter version of this one are kept
        // until the refined ones arrive, as in Spotlight.
        if !trimmed.localizedCaseInsensitiveContains(text) || text.isEmpty { hits = [] }
        text = trimmed
        pending?.cancel()
        stop()
        definition = Self.define(trimmed)
        guard !trimmed.isEmpty else {
            hits = []
            return
        }
        // Wait for a pause in typing, as Spotlight does, so each keystroke does not start a full query.
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.start(trimmed)
        }
    }

    func stop() {
        query?.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        query = nil
        searching = false
    }

    private func start(_ text: String) {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
        // Each word must appear in the name, so "9570 P1 2026" finds "Econ_9570_P1_2026.pdf".
        let words = escaped.split(whereSeparator: \.isWhitespace)
        let names = words.map { "(kMDItemDisplayName == \"*\($0)*\"cd)" }.joined(separator: " && ")
        let format = "(\(names)) || (kMDItemTextContent == \"\(escaped)*\"cdw)"
        guard let predicate = NSPredicate(fromMetadataQueryString: format) else { return }
        let query = NSMetadataQuery()
        query.predicate = predicate
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        query.notificationBatchingInterval = 0.08
        // Show the first batch as soon as the index returns it, then refine when gathering finishes.
        observers = [
            NotificationCenter.default.addObserver(forName: .NSMetadataQueryGatheringProgress, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.collect(text, final: false) }
            },
            NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.collect(text, final: true) }
            },
        ]
        self.query = query
        searching = true
        if !query.start() { stop() }
    }

    private func collect(_ text: String, final: Bool) {
        guard let query, text == self.text else { return }
        query.disableUpdates()
        defer { if !final { query.enableUpdates() } }
        let home = URL.homeDirectory.path
        var found: [SpotlightHit] = []
        for index in 0..<min(query.resultCount, Self.candidateLimit) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let types = item.value(forAttribute: "kMDItemContentTypeTree") as? [String] ?? []
            let category = SpotlightCategory.from(contentTypes: types)
            // Spotlight leaves out hidden items and the insides of ~/Library, except apps and the
            // iCloud Drive and cloud storage folders that live there.
            if path.contains("/.") { continue }
            if category != .applications, path.hasPrefix(home + "/Library/"),
               !Self.cloudFolders.contains(where: { path.hasPrefix(home + $0) }) { continue }
            if path.contains(".app/") { continue }   // files inside app bundles
            let name = item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String
                ?? (path as NSString).lastPathComponent
            if SearchNoise.hides(path: path, name: name, query: text, isSystemSetting: category == .systemSettings) { continue }
            // The more recent of when the file was last opened and last edited.
            let lastUsed = [item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date,
                            item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date].compactMap { $0 }.max()
            let score = SpotlightRanking.score(name: name, query: text, lastUsed: lastUsed,
                                               isApplication: category == .applications)
                + SearchPriority.boost(path: path, category: category, studentRoots: context.studentRoots,
                                       lessonFolder: context.lessonFolder)
                + context.learned.boost(query: text, resultID: "file:" + path)
            found.append(SpotlightHit(url: URL(fileURLWithPath: path), name: name, category: category, score: score))
        }
        let ranked = Array(found.sorted { $0.score > $1.score }.prefix(Self.resultLimit))
        if ranked != hits { hits = ranked }
        // Enough candidates already: stop early rather than wait for every weak content match.
        if final || query.resultCount >= Self.candidateLimit { stop() }
    }

    /// The Dictionary app's definition of a single word, shortened, or nil.
    private static func define(_ text: String) -> (word: String, text: String)? {
        guard text.count >= 3, text.count <= 40, text.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }) else { return nil }
        let range = CFRange(location: 0, length: (text as NSString).length)
        guard let definition = DCSCopyTextDefinition(nil, text as CFString, range)?.takeRetainedValue() as String?,
              !definition.isEmpty else { return nil }
        return (text, String(definition.prefix(600)))
    }
}

/// A Quick Look preview of a file, as in Spotlight's preview pane.
struct QuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact) ?? QLPreviewView()
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url { view.previewItem = url as NSURL }
    }

    // QLPreviewView closes itself with its window (shouldCloseWithWindow). Calling close() while the
    // view is being torn down trips a Quick Look assertion and aborts the app, so only clear the item.
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.previewItem = nil
    }
}
