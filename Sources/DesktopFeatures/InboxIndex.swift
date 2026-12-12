import Foundation
import DesktopCore

/// One short-lived query per open or manual refresh. Limit both query scope and result processing.
@MainActor
final class InboxIndex {
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        query?.stop()
        query = nil
    }

    func refresh(_ completion: @escaping @MainActor ([InboxFile]) -> Void) {
        stop()
        let query = NSMetadataQuery()
        let modified = NSMetadataItemFSContentChangeDateKey
        let extensions = InboxFile.documentTypes.map {
            NSPredicate(format: "%K ENDSWITH[c] %@", NSMetadataItemFSNameKey, "." + $0)
        }
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K >= %@", modified, Date().addingTimeInterval(-30 * 86_400) as NSDate),
            NSCompoundPredicate(orPredicateWithSubpredicates: extensions)
        ])
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: modified, ascending: false)]
        self.query = query
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering,
                                                           object: query, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(completion) }
        }
        if !query.start() { stop(); completion([]) }
    }

    private func finish(_ completion: @MainActor ([InboxFile]) -> Void) {
        guard let query else { return }
        query.stop()
        let home = URL.homeDirectory
        var items: [InboxFile] = []
        for index in 0..<min(500, query.resultCount) {
            guard let hit = query.result(at: index) as? NSMetadataItem,
                  let path = hit.value(forAttribute: NSMetadataItemPathKey) as? String,
                  let date = hit.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
                  !path.contains(".app/"), !path.contains("/node_modules/") else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: false)
            guard RecentDocuments.isWorthShowing(url, home: home),
                  InboxFile.documentTypes.contains(url.pathExtension.lowercased()) else { continue }
            items.append(.init(url: url, date: date, source: .documents))
            if items.count == 100 { break }
        }
        stop()
        completion(items)
    }
}
