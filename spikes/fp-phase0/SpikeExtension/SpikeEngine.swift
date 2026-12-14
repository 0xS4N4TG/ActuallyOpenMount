import FileProvider
import Foundation

/// Talks to the spike server on 127.0.0.1 with the port and token from
/// ~/Library/Application Support/SealdriveSpike/engine.json, read through
/// the extension's read-only temporary exception (PRD 5.2, method C).
final class SpikeEngine {
    struct Entry: Decodable {
        var name: String
        var size: Int64
        var modTime: Int64
    }

    private struct Endpoint: Decodable {
        var port: Int
        var token: String
    }

    private let session = URLSession(configuration: .ephemeral)

    /// The real home folder. Inside the sandbox, NSHomeDirectory() is the
    /// container, so ask the user database instead.
    private var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    private func endpoint() throws -> Endpoint {
        let path = realHome + "/Library/Application Support/SealdriveSpike/engine.json"
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try JSONDecoder().decode(Endpoint.self, from: data)
    }

    private func request(_ path: String, method: String = "GET") throws -> URLRequest {
        let ep = try endpoint()
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(ep.port)\(path)")!)
        r.httpMethod = method
        r.setValue("Bearer \(ep.token)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func check(_ resp: URLResponse) throws {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw NSFileProviderError(.notAuthenticated) }
        if code == 404 { throw NSFileProviderError(.noSuchItem) }
        if !(200..<300).contains(code) { throw NSFileProviderError(.serverUnreachable) }
    }

    func list() async throws -> [Entry] {
        let (data, resp) = try await session.data(for: try request("/list"))
        try check(resp)
        return (try? JSONDecoder().decode([Entry]?.self, from: data)) ?? []
    }

    /// Downloads name (or a byte range of it) into the file at dest,
    /// writing the bytes at offset `at`.
    func download(_ name: String, range: Range<Int>?, to dest: URL, at offset: Int) async throws {
        var r = try request("/file/" + escape(name))
        if let range { r.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range") }
        let (tmp, resp) = try await session.download(for: r)
        try check(resp)
        if !FileManager.default.fileExists(atPath: dest.path) {
            FileManager.default.createFile(atPath: dest.path, contents: nil)
        }
        let out = try FileHandle(forWritingTo: dest)
        defer { try? out.close() }
        try out.seek(toOffset: UInt64(offset))
        let input = try FileHandle(forReadingFrom: tmp)
        defer { try? input.close(); try? FileManager.default.removeItem(at: tmp) }
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try out.write(contentsOf: chunk)
        }
    }

    /// Streams the file at url to the server (PRD 6.4).
    func upload(_ url: URL, as name: String) async throws -> Entry {
        let r = try request("/upload/" + escape(name), method: "PUT")
        let (data, resp) = try await session.upload(for: r, fromFile: url)
        try check(resp)
        return try JSONDecoder().decode(Entry.self, from: data)
    }

    /// Sends a line to the server's terminal. Never fails.
    func log(_ line: String) {
        NSLog("SealdriveSpike: %@", line)
        guard var r = try? request("/log", method: "POST") else { return }
        r.httpBody = Data(line.utf8)
        session.dataTask(with: r).resume()
    }

    func mapped(_ error: Error) -> Error {
        if (error as NSError).domain == NSFileProviderErrorDomain { return error }
        log("error: \(error.localizedDescription)")
        return NSFileProviderError(.serverUnreachable)
    }

    private func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
}
