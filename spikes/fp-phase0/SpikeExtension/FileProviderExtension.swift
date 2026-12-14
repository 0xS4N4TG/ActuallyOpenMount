import FileProvider
import Foundation
import UniformTypeIdentifiers

// Phase 0 spike extension. It lists the files the spike server serves and
// reports every interesting call to the server's terminal, so each check in
// docs/prd-file-provider.md section 10 can be read off there:
//   CHECK 1  partial fetching   (fetchPartialContents with Range requests)
//   CHECK 2  upload path        (createItem / modifyItem stream to PUT)
//   CHECK 3  Keep Downloaded    (what Finder's action changes on the item)

final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension, NSFileProviderPartialContentFetching {
    let domain: NSFileProviderDomain
    let engine = SpikeEngine()

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        super.init()
        engine.log("extension started for domain \(domain.identifier.rawValue)")
    }

    func invalidate() {}

    func item(for identifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest,
              completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
        Task {
            if identifier == .rootContainer { return completionHandler(SpikeItem.root, nil) }
            do {
                let all = try await engine.list()
                if let e = all.first(where: { $0.name == identifier.rawValue }) {
                    completionHandler(SpikeItem(e), nil)
                } else {
                    completionHandler(nil, NSFileProviderError(.noSuchItem))
                }
            } catch { completionHandler(nil, engine.mapped(error)) }
        }
        return Progress()
    }

    // Whole-file download, used when partial fetching isn't.
    func fetchContents(for itemIdentifier: NSFileProviderItemIdentifier, version requestedVersion: NSFileProviderItemVersion?,
                       request: NSFileProviderRequest,
                       completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 1)
        Task {
            do {
                let name = itemIdentifier.rawValue
                let tmp = try tempURL()
                try await engine.download(name, range: nil, to: tmp, at: 0)
                let item = try await engine.list().first { $0.name == name }.map(SpikeItem.init)
                progress.completedUnitCount = 1
                engine.log("fetchContents (whole file) \(name)")
                completionHandler(tmp, item, nil)
            } catch { completionHandler(nil, nil, engine.mapped(error)) }
        }
        return progress
    }

    // CHECK 1: streaming. The server prints the Range of every request.
    func fetchPartialContents(for itemIdentifier: NSFileProviderItemIdentifier, version requestedVersion: NSFileProviderItemVersion,
                              request: NSFileProviderRequest, minimalRange requestedRange: NSRange, aligningTo alignment: Int,
                              options: NSFileProviderFetchContentsOptions = [],
                              completionHandler: @escaping (URL?, NSFileProviderItem?, NSRange, NSFileProviderMaterializationFlags, Error?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 1)
        Task {
            do {
                let name = itemIdentifier.rawValue
                guard let e = try await engine.list().first(where: { $0.name == name }) else {
                    return completionHandler(nil, nil, NSRange(), [], NSFileProviderError(.noSuchItem))
                }
                // Round out to the alignment, and to at least 4 MiB, so a
                // player reading ahead doesn't make tiny requests.
                let a = max(alignment, 1)
                let start = (requestedRange.location / a) * a
                var end = requestedRange.location + requestedRange.length
                end = max(end, start + 4 << 20)
                end = ((end + a - 1) / a) * a
                end = min(end, Int(e.size))
                let tmp = try tempURL()
                FileManager.default.createFile(atPath: tmp.path, contents: nil)
                try await engine.download(name, range: start..<end, to: tmp, at: start)
                engine.log("fetchPartialContents \(name) asked \(requestedRange.location)+\(requestedRange.length) align \(alignment), gave \(start)..<\(end) of \(e.size)")
                progress.completedUnitCount = 1
                completionHandler(tmp, SpikeItem(e), NSRange(location: start, length: end - start), [], nil)
            } catch { completionHandler(nil, nil, NSRange(), [], engine.mapped(error)) }
        }
        return progress
    }

    // CHECK 2: a new file saved or dragged into the domain.
    func createItem(basedOn itemTemplate: NSFileProviderItem, fields: NSFileProviderItemFields, contents url: URL?,
                    options: NSFileProviderCreateItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        Task {
            do {
                guard let url else {
                    engine.log("createItem \(itemTemplate.filename) without contents (folder?), not supported in the spike")
                    return completionHandler(nil, [], false, NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
                }
                let e = try await engine.upload(url, as: itemTemplate.filename)
                engine.log("createItem \(itemTemplate.filename): uploaded \(e.size) bytes from \(url.path)")
                completionHandler(SpikeItem(e, inUploads: true), [], false, nil)
            } catch { completionHandler(nil, [], false, engine.mapped(error)) }
        }
        return Progress()
    }

    // CHECK 2 (edits) and CHECK 3 (Finder's Keep Downloaded).
    func modifyItem(_ item: NSFileProviderItem, baseVersion version: NSFileProviderItemVersion, changedFields: NSFileProviderItemFields,
                    contents newContents: URL?, options: NSFileProviderModifyItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        Task {
            engine.log("modifyItem \(item.filename) changedFields rawValue \(changedFields.rawValue) \(describe(changedFields))")
            // NSFileProviderItemFields has no content-policy field in the
            // SDK, so log whatever the item now says, plus any field bits
            // the SDK doesn't name, to see how Keep Downloaded arrives.
            let policy: NSFileProviderContentPolicy? = item.contentPolicy
            if let p = policy {
                engine.log("CHECK 3  \(item.filename) arrives with contentPolicy \(p.rawValue) (\(name(p)))")
            }
            do {
                if let newContents, changedFields.contains(.contents) {
                    let e = try await engine.upload(newContents, as: item.filename)
                    engine.log("modifyItem \(item.filename): uploaded \(e.size) bytes")
                }
                completionHandler(item, [], false, nil)
            } catch { completionHandler(nil, [], false, engine.mapped(error)) }
        }
        return Progress()
    }

    func deleteItem(identifier: NSFileProviderItemIdentifier, baseVersion version: NSFileProviderItemVersion,
                    options: NSFileProviderDeleteItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (Error?) -> Void) -> Progress {
        engine.log("deleteItem \(identifier.rawValue) (ignored in the spike)")
        completionHandler(nil)
        return Progress()
    }

    func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest) throws -> NSFileProviderEnumerator {
        SpikeEnumerator(container: containerItemIdentifier, engine: engine)
    }

    private func tempURL() throws -> URL {
        let dir = try NSFileProviderManager(for: domain)?.temporaryDirectoryURL() ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent(UUID().uuidString)
    }

    private func describe(_ f: NSFileProviderItemFields) -> String {
        var parts: [String] = []
        if f.contains(.contents) { parts.append("contents") }
        if f.contains(.filename) { parts.append("filename") }
        if f.contains(.parentItemIdentifier) { parts.append("parent") }
        if f.contains(.lastUsedDate) { parts.append("lastUsedDate") }
        if f.contains(.tagData) { parts.append("tagData") }
        if f.contains(.favoriteRank) { parts.append("favoriteRank") }
        if f.contains(.extendedAttributes) { parts.append("extendedAttributes") }
        if f.contains(.fileSystemFlags) { parts.append("fileSystemFlags") }
        if f.contains(.contentModificationDate) { parts.append("contentModificationDate") }
        if f.contains(.creationDate) { parts.append("creationDate") }
        if f.contains(.typeAndCreator) { parts.append("typeAndCreator") }
        return "[" + parts.joined(separator: ", ") + "]"
    }

    @available(macOS 13.0, *)
    private func name(_ p: NSFileProviderContentPolicy) -> String {
        switch p {
        case .inherited: return "inherited"
        case .downloadLazily: return "downloadLazily"
        case .downloadLazilyAndEvictOnRemoteUpdate: return "downloadLazilyAndEvictOnRemoteUpdate"
        case .downloadEagerlyAndKeepDownloaded: return "downloadEagerlyAndKeepDownloaded"
        @unknown default: return "unknown"
        }
    }
}

final class SpikeEnumerator: NSObject, NSFileProviderEnumerator {
    let container: NSFileProviderItemIdentifier
    let engine: SpikeEngine

    init(container: NSFileProviderItemIdentifier, engine: SpikeEngine) {
        self.container = container
        self.engine = engine
    }

    func invalidate() {}

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        Task {
            guard container == .rootContainer || container == .workingSet else {
                observer.finishEnumerating(upTo: nil)
                return
            }
            do {
                let items = try await engine.list().map { SpikeItem($0) }
                observer.didEnumerate(items)
                observer.finishEnumerating(upTo: nil)
            } catch { observer.finishEnumeratingWithError(engine.mapped(error)) }
        }
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        observer.finishEnumeratingChanges(upTo: anchor, moreComing: false)
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        completionHandler(NSFileProviderSyncAnchor(Data("spike".utf8)))
    }
}

final class SpikeItem: NSObject, NSFileProviderItem {
    let itemIdentifier: NSFileProviderItemIdentifier
    let parentItemIdentifier: NSFileProviderItemIdentifier = .rootContainer
    let filename: String
    let size: Int64
    let modTime: Int64
    let isFolder: Bool

    static let root = SpikeItem(id: .rootContainer, name: "SealdriveSpike", size: 0, modTime: 0, folder: true)

    init(id: NSFileProviderItemIdentifier, name: String, size: Int64, modTime: Int64, folder: Bool) {
        itemIdentifier = id
        filename = name
        self.size = size
        self.modTime = modTime
        isFolder = folder
    }

    convenience init(_ e: SpikeEngine.Entry, inUploads: Bool = false) {
        self.init(id: NSFileProviderItemIdentifier(e.name), name: e.name, size: e.size, modTime: e.modTime, folder: false)
    }

    var contentType: UTType {
        isFolder ? .folder : (UTType(filenameExtension: (filename as NSString).pathExtension) ?? .data)
    }

    var capabilities: NSFileProviderItemCapabilities {
        isFolder ? [.allowsReading, .allowsContentEnumerating, .allowsAddingSubItems]
                 : [.allowsReading, .allowsWriting, .allowsRenaming, .allowsDeleting]
    }

    var documentSize: NSNumber? { isFolder ? nil : NSNumber(value: size) }

    var contentModificationDate: Date? { modTime > 0 ? Date(timeIntervalSince1970: TimeInterval(modTime)) : nil }

    var itemVersion: NSFileProviderItemVersion {
        let v = Data("\(size)-\(modTime)".utf8)
        return NSFileProviderItemVersion(contentVersion: v, metadataVersion: v)
    }

    // CHECK 3: files named keep-* ask the system to download them at once
    // and keep them; everything else downloads on demand.
    @available(macOS 13.0, *)
    var contentPolicy: NSFileProviderContentPolicy {
        filename.hasPrefix("keep-") ? .downloadEagerlyAndKeepDownloaded : .inherited
    }
}
