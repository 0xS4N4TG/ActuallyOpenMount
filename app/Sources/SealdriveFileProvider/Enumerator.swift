import FileProvider

/// Lists a folder, the Trash or the working set in pages of 200, and
/// reports changes from the engine's change journal (PRD 6.2).
final class FPEnumerator: NSObject, NSFileProviderEnumerator {
    let container: NSFileProviderItemIdentifier
    let api: EngineAPI

    init(container: NSFileProviderItemIdentifier, api: EngineAPI) {
        self.container = container
        self.api = api
    }

    func invalidate() {}

    /// Engine page tokens travel as "p:<token>". Anything else, such as the
    /// system's initial page values, means the first page.
    private static func token(_ page: NSFileProviderPage) -> String {
        let s = String(decoding: page.rawValue, as: UTF8.self)
        return s.hasPrefix("p:") ? String(s.dropFirst(2)) : ""
    }

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        let token = Self.token(page)
        Task {
            do {
                let pg: FPPage
                if container == .workingSet {
                    pg = try await api.workingSet(page: token)
                } else {
                    pg = try await api.children(of: FPItem.engineID(container), page: token)
                }
                observer.didEnumerate(pg.items.map { FPItem($0) as NSFileProviderItem })
                var next: NSFileProviderPage?
                if let n = pg.next, !n.isEmpty { next = NSFileProviderPage(Data(("p:" + n).utf8)) }
                observer.finishEnumerating(upTo: next)
            } catch {
                observer.finishEnumeratingWithError(api.finderError(error))
            }
        }
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        let from = String(decoding: anchor.rawValue, as: UTF8.self)
        Task {
            do {
                let ch = try await api.changes(since: from)
                if !ch.updated.isEmpty {
                    observer.didUpdate(ch.updated.map { FPItem($0) as NSFileProviderItem })
                }
                let gone = ch.deleted.filter { $0 != "root" && $0 != "trash" }.map(FPItem.identifier)
                if !gone.isEmpty { observer.didDeleteItems(withIdentifiers: gone) }
                observer.finishEnumeratingChanges(upTo: NSFileProviderSyncAnchor(Data(ch.anchor.utf8)), moreComing: ch.moreComing)
            } catch {
                observer.finishEnumeratingWithError(api.finderError(error))
            }
        }
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        Task {
            let a = try? await api.anchor()
            completionHandler(a.map { NSFileProviderSyncAnchor(Data($0.utf8)) })
        }
    }
}
