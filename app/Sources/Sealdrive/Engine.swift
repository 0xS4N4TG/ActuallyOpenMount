import Foundation
import Security

// MARK: - Models (mirror engine/internal/engine JSON)

struct Account: Codable, Equatable {
    var userId: String
    var email: String
    var name: String
    var usageBytes: Int64
    var limitBytes: Int64
}

struct UploadView: Codable, Equatable {
    var name: String
    var size: Int64
    var done: Int64
    var since: String
}

/// A file in Drive that doesn't match Sealdrive's signed list of your files.
struct IntegrityProblem: Codable, Equatable, Hashable {
    var name: String
    var kind: String // changed, unknown or missing
}

struct IntegrityView: Codable, Equatable {
    var checking: Bool
    var problems: [IntegrityProblem]?
    var error: String?

    var problemList: [IntegrityProblem] { problems ?? [] }
}

struct EngineStatus: Codable, Equatable {
    var signedIn: Bool
    var account: Account?
    var hasVault: Bool
    var vaultId: String?
    var connected: Bool
    var paused: Bool
    var uploads: [UploadView]?
    var pendingUploads: Int
    var uploadBytes: Int64
    var uploadDone: Int64
    var onMacBytes: Int64
    var tokenGen: Int
    var lastError: String?
    var integrity: IntegrityView?
    /// Moves whenever Finder has something new to show.
    var fpAnchor: String?

    static let empty = EngineStatus(signedIn: false, account: nil, hasVault: false, vaultId: nil, connected: false,
                                    paused: false, uploads: [], pendingUploads: 0,
                                    uploadBytes: 0, uploadDone: 0, onMacBytes: 0, tokenGen: 0, lastError: nil)

    var uploadList: [UploadView] { uploads ?? [] }
    var isUploading: Bool { pendingUploads > 0 || !uploadList.isEmpty }
}

struct VaultInfo: Codable {
    var exists: Bool
    var vaultId: String?
    var createdAt: Date?
}

struct Keys: Codable {
    var masterKey: String
    var recoveryKey: String?
    var vaultId: String
}

struct FileItem: Codable, Identifiable, Hashable {
    var name: String
    var path: String
    var isDir: Bool
    var size: Int64
    var modified: Date?
    var onMac: Int64?
    var offline: Bool?
    var id: String { path }
}

struct DeletedItem: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var isDir: Bool
    var size: Int64
    var deletedAt: Date
    var expiresAt: Date
}

struct FileVersion: Codable, Identifiable, Hashable {
    var id: String
    var modified: Date
    var size: Int64
    var current: Bool
}

/// An item of the Finder location, as /fp/lookup returns it.
struct FinderItem: Codable {
    var id: String
    var name: String
    var dir: Bool
    var pinned: Bool
}

/// The answer to a request about many paths: the ones that didn't work,
/// and for Keep on This Mac the Finder ID of each one that did.
struct BatchResult: Codable {
    struct Failure: Codable {
        var path: String
        var error: String
    }
    struct Item: Codable {
        var path: String
        var id: String
    }
    var failed: [Failure]?
    var items: [Item]?
}

/// GET /stats: the drive added up from the engine's item list.
struct DriveTotals: Codable {
    var files: Int
    var folders: Int
    var bytes: Int64
    var byExt: [String: Int64]?
    var complete: Bool
}

struct SignInResult: Codable {
    var token: String
    var account: Account?
}

struct Empty: Codable {}

// MARK: - Errors

struct EngineError: LocalizedError {
    var message: String
    var kind: String
    var status: Int
    var errorDescription: String? { message }

    static func notRunning() -> EngineError {
        EngineError(message: "Lockling's background engine isn't running.", kind: "notRunning", status: 0)
    }
}

// MARK: - Settings passed to the engine on start

struct EngineConfig: Encodable {
    var clientId: String
    var clientSecret: String
    var supportDir: String
    var cacheDir: String
    var apiToken: String
    var topFolder: String
}

// MARK: - Client

/// Starts the bundled `sealdrive-engine` and talks to its local control API.
/// The engine listens on 127.0.0.1 only and needs a random bearer token that
/// only this process knows. It quits by itself when this app goes away,
/// because its stdin closes.
final class EngineClient: @unchecked Sendable {
    let apiToken: String
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private(set) var port: Int = 0
    private let session: URLSession
    var onExit: ((Int32) -> Void)?

    init() {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        apiToken = bytes.map { String(format: "%02x", $0) }.joined()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15 * 60
        cfg.timeoutIntervalForResource = 15 * 60
        cfg.connectionProxyDictionary = [:] // never route local calls through a proxy
        cfg.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: cfg)
    }

    var isRunning: Bool { process?.isRunning ?? false }

    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Sealdrive/engine.log")
    }

    private static func logHandle() -> FileHandle? {
        let url = logURL
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? Int, size > 5_000_000 {
            try? fm.removeItem(at: url)
        }
        if !fm.fileExists(atPath: url.path) {
            // Only you can read it: engine messages can name your files.
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let h = try? FileHandle(forWritingTo: url)
        _ = try? h?.seekToEnd()
        return h
    }

    func start(config: EngineConfig) async throws {
        guard let exe = Bundle.main.url(forAuxiliaryExecutable: "sealdrive-engine") else {
            throw EngineError(message: "The engine is missing from the app bundle. Build the app with scripts/build-app.sh.",
                              kind: "missing", status: 0)
        }
        let p = Process()
        p.executableURL = exe
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        if let log = Self.logHandle() { p.standardError = log }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            DispatchQueue.main.async { self?.onExit?(code) }
        }
        try p.run()
        process = p
        stdinPipe = inPipe
        stdoutPipe = outPipe

        var line = try JSONEncoder().encode(config)
        line.append(0x0A)
        try inPipe.fileHandleForWriting.write(contentsOf: line)

        let reader = outPipe.fileHandleForReading
        let port: Int = try await withThrowingTaskGroup(of: Int.self) { group in
            group.addTask {
                for try await l in reader.bytes.lines {
                    if let d = l.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                       let port = obj["port"] as? Int {
                        return port
                    }
                }
                throw EngineError(message: "The engine stopped before it was ready. Its log is in ~/Library/Logs/Sealdrive/engine.log.",
                                  kind: "start", status: 0)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 30_000_000_000)
                p.terminate() // ends the reader above
                throw EngineError(message: "The engine took too long to start.", kind: "start", status: 0)
            }
            guard let first = try await group.next() else { throw EngineError.notRunning() }
            group.cancelAll()
            return first
        }
        self.port = port
    }

    /// Asks the engine to finish uploads and exit, then waits.
    func shutdown(timeout: TimeInterval) async {
        guard let p = process, p.isRunning else { return }
        _ = try? await post("/shutdown") as Empty
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        if p.isRunning { p.terminate() }
    }

    // MARK: Requests

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let date = parseDate(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad date \(s)"))
        }
        return d
    }()

    /// Go writes RFC 3339 times with up to nine fraction digits; drop them.
    static func parseDate(_ s: String) -> Date? {
        let trimmed = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await request("GET", path, query: query, body: nil)
    }

    func post<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        try await request("POST", path, query: [:], body: body)
    }

    /// GET for lists: Go may send `null` for an empty list.
    func list<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> [T] {
        let v: [T]? = try await request("GET", path, query: query, body: nil)
        return v ?? []
    }

    private func request<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: [String: Any]?) async throws -> T {
        guard port > 0, isRunning else { throw EngineError.notRunning() }
        guard var comps = URLComponents(string: "http://127.0.0.1:\(port)\(path)") else { throw EngineError.notRunning() }
        if !query.isEmpty {
            comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLComponents leaves "+" alone, but Go reads it as a space.
            comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = comps.url else { throw EngineError.notRunning() }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        if method == "POST" {
            req.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:])
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw EngineError(message: (obj?["error"] as? String) ?? "The engine answered with error \(code).",
                              kind: (obj?["kind"] as? String) ?? "error", status: code)
        }
        return try Self.decoder.decode(T.self, from: data)
    }
}
