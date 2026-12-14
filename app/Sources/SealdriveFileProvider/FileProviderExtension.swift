import FileProvider
import Foundation
import UniformTypeIdentifiers

/// Sealdrive's Finder extension. It holds no keys and does no crypto: it
/// turns File Provider calls into requests to sealdrive-engine's /fp API,
/// which decrypts and encrypts (PRD 5.1).
final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension, NSFileProviderPartialContentFetching {
    let domain: NSFileProviderDomain
    let api: EngineAPI

    /// Smallest range fetched for streaming, so a player reading ahead
    /// doesn't make tiny requests.
    static let minChunk: Int64 = 4 << 20

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        api = EngineAPI(domain: domain)
        super.init()
    }

    func invalidate() {
        api.invalidate()
    }

    /// Where downloads are written before the system takes them: the
    /// domain's own temporary folder, on the same volume as the files.
    private func tempDir() throws -> URL {
        if let m = NSFileProviderManager(for: domain) {
            return try m.temporaryDirectoryURL()
        }
        return FileManager.default.temporaryDirectory
    }

    // MARK: Reading

    func item(for identifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest,
              completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 1)
        Task {
            do {
                let d = try await api.item(FPItem.engineID(identifier))
                progress.completedUnitCount = 1
                completionHandler(FPItem(d), nil)
            } catch {
                completionHandler(nil, api.finderError(error))
            }
        }
        return progress
    }

    func fetchContents(for itemIdentifier: NSFileProviderItemIdentifier, version requestedVersion: NSFileProviderItemVersion?,
                       request: NSFileProviderRequest,
                       completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 100)
        let id = FPItem.engineID(itemIdentifier)
        Task {
            do {
                let dir = try tempDir()
                // Fetch the newest version. If it changes while downloading,
                // start once more from the new one.
                var attempt = 0
                while true {
                    let item = try await api.item(id)
                    do {
                        let url = try await api.download(id: id, version: item.contentVersion, range: nil, into: dir, progress: progress)
                        progress.completedUnitCount = progress.totalUnitCount
                        completionHandler(url, FPItem(item), nil)
                        return
                    } catch EngineAPIError.versionChanged where attempt == 0 {
                        attempt += 1
                    }
                }
            } catch {
                completionHandler(nil, nil, api.finderError(error))
            }
        }
        return progress
    }

    /// Streaming (PRD 6.3): only the bytes asked for, rounded out to the
    /// alignment and to at least 4 MiB, written at their offset in a
    /// sparse file the size of the whole file.
    func fetchPartialContents(for itemIdentifier: NSFileProviderItemIdentifier, version requestedVersion: NSFileProviderItemVersion,
                              request: NSFileProviderRequest, minimalRange requestedRange: NSRange, aligningTo alignment: Int,
                              options: NSFileProviderFetchContentsOptions = [],
                              completionHandler: @escaping (URL?, NSFileProviderItem?, NSRange, NSFileProviderMaterializationFlags, Error?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 100)
        let id = FPItem.engineID(itemIdentifier)
        let version = String(decoding: requestedVersion.contentVersion, as: UTF8.self)
        Task {
            do {
                let dir = try tempDir()
                let item = try await api.item(id)
                guard item.contentVersion == version else { throw EngineAPIError.versionChanged }
                let size = item.size
                let out = dir.appendingPathComponent(UUID().uuidString)
                guard FileManager.default.createFile(atPath: out.path, contents: nil) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                if size == 0 {
                    completionHandler(out, FPItem(item), NSRange(location: 0, length: 0), [], nil)
                    return
                }
                let a = Int64(max(alignment, 1))
                let start = Int64(requestedRange.location) / a * a
                var end = Int64(requestedRange.location) + Int64(requestedRange.length)
                end = max(end, start + Self.minChunk)
                end = (end + a - 1) / a * a
                end = min(end, size)
                guard start < end else { throw NSFileProviderError(.cannotSynchronize) }

                let part = try await api.download(id: id, version: version, range: start..<end, into: dir, progress: progress)
                defer { try? FileManager.default.removeItem(at: part) }
                let w = try FileHandle(forWritingTo: out)
                defer { try? w.close() }
                try w.truncate(atOffset: UInt64(size))
                try w.seek(toOffset: UInt64(start))
                let r = try FileHandle(forReadingFrom: part)
                defer { try? r.close() }
                var written: Int64 = 0
                while let chunk = try r.read(upToCount: 1 << 20), !chunk.isEmpty {
                    try w.write(contentsOf: chunk)
                    written += Int64(chunk.count)
                }
                guard written == end - start else { throw NSFileProviderError(.serverUnreachable) }
                progress.completedUnitCount = progress.totalUnitCount
                completionHandler(out, FPItem(item), NSRange(location: Int(start), length: Int(end - start)), [], nil)
            } catch {
                completionHandler(nil, nil, NSRange(location: 0, length: 0), [], api.finderError(error))
            }
        }
        return progress
    }

    func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest) throws -> NSFileProviderEnumerator {
        FPEnumerator(container: containerItemIdentifier, api: api)
    }

    // MARK: Writing (phase 3)

    func createItem(basedOn itemTemplate: NSFileProviderItem, fields: NSFileProviderItemFields, contents url: URL?,
                    options: NSFileProviderCreateItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        completionHandler(nil, [], false, NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        return Progress()
    }

    func modifyItem(_ item: NSFileProviderItem, baseVersion version: NSFileProviderItemVersion, changedFields: NSFileProviderItemFields,
                    contents newContents: URL?, options: NSFileProviderModifyItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        completionHandler(nil, [], false, NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        return Progress()
    }

    func deleteItem(identifier: NSFileProviderItemIdentifier, baseVersion version: NSFileProviderItemVersion,
                    options: NSFileProviderDeleteItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (Error?) -> Void) -> Progress {
        completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        return Progress()
    }
}
