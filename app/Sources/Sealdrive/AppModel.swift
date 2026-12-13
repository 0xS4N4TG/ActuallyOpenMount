import AppKit
import ServiceManagement
import SwiftUI

enum WindowTab: String, CaseIterable, Identifiable {
    case drive, files, offline, deleted, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .drive: return "Drive"
        case .files: return "Files"
        case .offline: return "Offline"
        case .deleted: return "Recently Deleted"
        case .settings: return "Settings"
        }
    }
}

/// A file dropped on the menu bar icon or the drop area.
struct DropFile: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var saved = false
    var failed: String?
}

enum Prefs {
    static let mountPoint = "mountPoint"     // "" = ~/Sealdrive
    static let cacheSize = "cacheSize"       // e.g. "10G"
    static var defaultMountPoint: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Sealdrive").path
    }
}

enum AppConfig {
    /// Filled in by scripts/build-app.sh from your Google OAuth "Desktop app" client.
    static var clientID: String { Bundle.main.object(forInfoDictionaryKey: "SealdriveGoogleClientID") as? String ?? "" }
    static var clientSecret: String { Bundle.main.object(forInfoDictionaryKey: "SealdriveGoogleClientSecret") as? String ?? "" }
    static var isConfigured: Bool {
        !clientID.isEmpty && !clientID.contains("REPLACE") && clientID.hasSuffix(".apps.googleusercontent.com")
    }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case starting
        case failed(String)
        case signedOut
        case signingIn
        case checking
        case createPassword
        case showRecoveryKey(String)
        case unlock
        case recover
        case ready
    }

    static let shared = AppModel()

    @Published var phase: Phase = .starting
    @Published var status = EngineStatus.empty
    @Published var itemCount: Int?
    @Published var uploadRate: Double = 0
    @Published var working = false
    @Published var message: String?
    /// The engine's error kind for `message`, such as "tampered".
    @Published var messageKind: String?
    @Published var dropFiles: [DropFile] = []
    @Published var tab: WindowTab = .drive

    let engine = EngineClient()
    private var lastTokenGen = -1
    private var pollTask: Task<Void, Never>?
    private var lastSample: (time: Date, done: Int64)?
    private var lastItemsRefresh = Date.distantPast
    private var signInTask: Task<Void, Never>?

    var account: Account? { status.account }
    var mountURL: URL? {
        guard status.mounted, let p = status.mountPoint, !p.isEmpty else { return nil }
        return URL(fileURLWithPath: p, isDirectory: true)
    }

    // MARK: Start-up

    func start() async {
        phase = .starting
        message = nil
        engine.onExit = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                if self.phase != .starting {
                    self.phase = .failed("Sealdrive's background engine stopped. Its log is in ~/Library/Logs/Sealdrive/engine.log.")
                }
            }
        }
        if !engine.isRunning {
            let fm = FileManager.default
            let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sealdrive")
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Sealdrive")
            try? fm.createDirectory(at: support, withIntermediateDirectories: true)
            try? fm.createDirectory(at: caches, withIntermediateDirectories: true)
            // Opened files are cached here decrypted. Keep them out of backups.
            var cacheURL = caches
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? cacheURL.setResourceValues(rv)
            let cfg = EngineConfig(clientId: AppConfig.clientID, clientSecret: AppConfig.clientSecret,
                                   supportDir: support.path, cacheDir: caches.path,
                                   apiToken: engine.apiToken, topFolder: "Sealdrive")
            do {
                try await engine.start(config: cfg)
            } catch {
                phase = .failed(error.localizedDescription)
                return
            }
        }
        startPolling()
        await resume()
    }

    /// Picks up where this Mac left off: saved Google sign-in, then key, then mount.
    func resume() async {
        if !engine.isRunning { await start(); return }
        guard AppConfig.isConfigured else {
            phase = .failed("This build has no Google sign-in set up yet. Add your Google OAuth client ID, then build again (see docs/google-setup.md).")
            return
        }
        guard let token = Keychain.get(Keychain.googleToken) else { phase = .signedOut; return }
        phase = .checking
        do {
            let _: [String: Account?] = try await engine.post("/session", ["token": token])
        } catch let e as EngineError where e.kind == "notSignedIn" || e.kind == "badRequest" {
            Keychain.delete(Keychain.googleToken)
            phase = .signedOut
            return
        } catch {
            phase = .failed("Couldn't reach Google Drive. \(error.localizedDescription)")
            return
        }
        await afterSignIn()
    }

    private func afterSignIn() async {
        phase = .checking
        do {
            let v: VaultInfo = try await engine.get("/vault")
            guard v.exists, let id = v.vaultId else { phase = .createPassword; return }
            if let mk = Keychain.get(Keychain.masterKey(id)) {
                do {
                    let _: Empty = try await engine.post("/vault/check", ["masterKey": mk])
                    await connect(masterKey: mk)
                    return
                } catch let e as EngineError where e.kind == "badKey" {
                    // The key on this Mac doesn't match the key file in Drive.
                    // It may still be the only thing that opens the files, so
                    // never delete it: move it aside under a new name and warn.
                    if let kept = Keychain.setAside(Keychain.masterKey(id)) {
                        phase = .unlock
                        message = "The key saved on this Mac doesn't match the Sealdrive key in Google Drive. "
                            + "Sealdrive kept the old key in your login keychain as \"\(kept)\". Don't delete it until your files open."
                        return
                    }
                }
            }
            phase = .unlock
        } catch {
            phase = .failed("Couldn't read your Sealdrive key from Google Drive. \(error.localizedDescription)")
        }
    }

    // MARK: Sign in

    func signIn() {
        message = nil
        phase = .signingIn
        signInTask = Task {
            do {
                let start: [String: String] = try await engine.post("/auth/start")
                if let s = start["url"], let url = URL(string: s) { NSWorkspace.shared.open(url) }
                let res: SignInResult = try await engine.post("/auth/wait")
                Keychain.set(res.token, for: Keychain.googleToken)
                await afterSignIn()
            } catch {
                if phase == .signingIn {
                    message = (error as? EngineError)?.message ?? error.localizedDescription
                    phase = .signedOut
                }
            }
        }
    }

    func cancelSignIn() {
        Task { _ = try? await engine.post("/auth/cancel") as Empty }
        signInTask?.cancel()
        phase = .signedOut
    }

    func signOut() async {
        // Files still uploading only exist in the local cache, which sign-out
        // deletes. Wait for them first.
        if status.pendingUploads > 0 || status.isUploading {
            message = "Some files are still uploading. Wait for them to finish, then sign out."
            return
        }
        do {
            let _: Empty = try await engine.post("/signout")
        } catch let e as EngineError where e.kind == "uploadsPending" {
            message = e.message
            return
        } catch {
            // Signed out on this Mac anyway; the engine may already be stopped.
        }
        Keychain.delete(Keychain.googleToken)
        if let id = status.vaultId { Keychain.delete(Keychain.masterKey(id)) }
        itemCount = nil
        phase = .signedOut
    }

    // MARK: Key setup

    func createVault(password: String) async {
        await run {
            let keys: Keys = try await self.engine.post("/vault/create", ["password": password])
            Keychain.set(keys.masterKey, for: Keychain.masterKey(keys.vaultId))
            self.phase = .showRecoveryKey(keys.recoveryKey ?? "")
        }
    }

    func finishRecoveryKey() async {
        var id = status.vaultId
        if id == nil { id = try? await vaultID() }
        guard let id, let mk = Keychain.get(Keychain.masterKey(id)) else {
            phase = .unlock
            return
        }
        await connect(masterKey: mk)
    }

    private func vaultID() async throws -> String? {
        let v: VaultInfo = try await engine.get("/vault")
        return v.vaultId
    }

    func unlock(password: String) async {
        await run {
            let keys: Keys = try await self.engine.post("/vault/unlock", ["password": password])
            Keychain.set(keys.masterKey, for: Keychain.masterKey(keys.vaultId))
            await self.connect(masterKey: keys.masterKey)
        }
    }

    func recover(recoveryKey: String, newPassword: String) async {
        await run {
            let keys: Keys = try await self.engine.post("/vault/recover", ["recoveryKey": recoveryKey, "newPassword": newPassword])
            Keychain.set(keys.masterKey, for: Keychain.masterKey(keys.vaultId))
            await self.connect(masterKey: keys.masterKey)
        }
    }

    private func currentMasterKey() throws -> String {
        guard let id = status.vaultId, let mk = Keychain.get(Keychain.masterKey(id)) else {
            throw EngineError(message: "This Mac doesn't hold the key right now. Unlock Sealdrive first.", kind: "badKey", status: 0)
        }
        return mk
    }

    func changePassword(_ newPassword: String) async throws {
        let mk = try currentMasterKey()
        let _: Empty = try await engine.post("/vault/password", ["masterKey": mk, "newPassword": newPassword])
    }

    func newRecoveryKey() async throws -> String {
        let mk = try currentMasterKey()
        let r: [String: String] = try await engine.post("/vault/recovery-key", ["masterKey": mk])
        return r["recoveryKey"] ?? ""
    }

    // MARK: Drive

    func connect(masterKey: String? = nil) async {
        let key: String
        if let masterKey { key = masterKey } else {
            guard let k = try? currentMasterKey() else { phase = .unlock; return }
            key = k
        }
        let d = UserDefaults.standard
        await run {
            let s: EngineStatus = try await self.engine.post("/drive/connect", [
                "masterKey": key,
                "mountPoint": d.string(forKey: Prefs.mountPoint) ?? "",
                "cacheMaxSize": d.string(forKey: Prefs.cacheSize) ?? "10G",
            ])
            self.status = s
            self.phase = .ready
            await self.refreshItems(force: true)
        }
        if phase != .ready && phase != .unlock {
            phase = .ready // signed in and unlocked; the Drive tab shows the error and a Connect button
        }
    }

    func eject() async {
        await run {
            let s: EngineStatus = try await self.engine.post("/drive/eject")
            self.status = s
            self.itemCount = nil
        }
    }

    func togglePause() {
        Task {
            let path = status.paused ? "/uploads/resume" : "/uploads/pause"
            if let s = try? await engine.post(path) as EngineStatus { status = s }
        }
    }

    /// Deletes the decrypted copies kept on this Mac. The engine only does
    /// this with the drive ejected, so eject, clear, and connect again.
    func removeDownloadedCopies() async {
        if status.isUploading {
            message = "Some files are still uploading. Wait for them to finish first."
            return
        }
        let wasConnected = status.connected
        if wasConnected { await eject() }
        if message != nil { return } // eject failed; leave things as they are
        await run {
            let _: Empty = try await self.engine.post("/cache/clear")
        }
        let clearError = message
        if wasConnected { await connect() }
        if message == nil { message = clearError }
    }

    /// True when Drive holds files that don't match Sealdrive's signed list,
    /// or the list itself was changed outside Sealdrive.
    var integrityAlarm: Bool {
        messageKind == "tampered" || !(status.integrity?.problemList.isEmpty ?? true)
    }

    /// After the person chose to keep what is in Drive now: eject, start a
    /// new signed list from the current files, and connect again.
    func trustCurrentFiles() async {
        if status.isUploading {
            message = "Some files are still uploading. Wait for them to finish first."
            return
        }
        guard let mk = try? currentMasterKey() else { phase = .unlock; return }
        if status.connected { await eject() }
        if message != nil && messageKind != "tampered" { return }
        await run {
            let _: Empty = try await self.engine.post("/integrity/trust", ["masterKey": mk])
        }
        if message != nil { return }
        await connect(masterKey: mk)
    }

    func reconnect() async {
        if status.connected { await eject() }
        await connect()
    }

    // MARK: Files

    func list(_ path: String) async throws -> [FileItem] {
        try await engine.list("/files", query: ["path": path])
    }

    func search(_ q: String, limit: Int = 30) async throws -> [FileItem] {
        try await engine.list("/search", query: ["q": q, "limit": String(limit)])
    }

    func delete(_ path: String) async throws {
        let _: Empty = try await engine.post("/files/delete", ["path": path])
        await refreshItems(force: true)
    }

    func trash() async throws -> [DeletedItem] { try await engine.list("/trash") }

    func restoreDeleted(_ id: String) async throws {
        let _: Empty = try await engine.post("/trash/restore", ["id": id])
        await refreshItems(force: true)
    }

    func deleteForever(_ id: String) async throws {
        let _: Empty = try await engine.post("/trash/delete", ["id": id])
    }

    func versions(_ path: String) async throws -> [FileVersion] {
        try await engine.list("/versions", query: ["path": path])
    }

    func restoreVersion(_ path: String, id: String, asCopy: Bool) async throws -> String {
        let r: [String: String] = try await engine.post("/versions/restore", ["path": path, "revisionId": id, "asCopy": asCopy])
        return r["path"] ?? path
    }

    func offline() async throws -> [String] { try await engine.list("/offline") }

    func setOffline(_ path: String, keep: Bool) async throws {
        let _: Empty = try await engine.post("/offline", ["path": path, "keep": keep])
    }

    func url(for path: String) -> URL? {
        guard let base = mountURL else { return nil }
        return path.isEmpty ? base : base.appendingPathComponent(path)
    }

    func open(_ path: String) {
        guard let u = url(for: path) else { return }
        NSWorkspace.shared.open(u)
    }

    func reveal(_ path: String) {
        guard let u = url(for: path) else { return }
        if path.isEmpty { NSWorkspace.shared.open(u) } else { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    func openDrive() {
        if let u = mountURL { NSWorkspace.shared.open(u) }
    }

    // MARK: Drops

    func handleDrop(_ urls: [URL]) {
        guard let base = mountURL else {
            message = "Connect the drive first, then drop your files again."
            return
        }
        for src in urls where src.isFileURL {
            let item = DropFile(name: src.lastPathComponent)
            dropFiles.append(item)
            let dest = Self.freeName(for: src.lastPathComponent, in: base)
            Task.detached(priority: .userInitiated) {
                var failure: String?
                do { try FileManager.default.copyItem(at: src, to: dest) } catch { failure = error.localizedDescription }
                let result = failure
                await MainActor.run {
                    if let i = self.dropFiles.firstIndex(where: { $0.id == item.id }) {
                        self.dropFiles[i].saved = result == nil
                        self.dropFiles[i].failed = result
                    }
                    self.clearDropsLater()
                }
            }
        }
    }

    func handleDrop(providers: [NSItemProvider]) {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in self.handleDrop([url]) }
            }
        }
    }

    private func clearDropsLater() {
        guard dropFiles.allSatisfy({ $0.saved || $0.failed != nil }) else { return }
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if dropFiles.allSatisfy({ $0.saved || $0.failed != nil }) { dropFiles.removeAll() }
        }
    }

    nonisolated static func freeName(for name: String, in dir: URL) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(name)
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    // MARK: Status polling

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                let busy = self.status.isUploading
                try? await Task.sleep(nanoseconds: busy ? 1_000_000_000 : 3_000_000_000)
            }
        }
    }

    private func poll() async {
        guard engine.isRunning, let s = try? await engine.get("/status") as EngineStatus else { return }
        // The engine refreshes the Google token as it goes; keep the newest copy.
        if s.signedIn && s.tokenGen != lastTokenGen {
            if let r = try? await engine.get("/session/token") as [String: AnyCodable],
               let tok = r["token"]?.string, !tok.isEmpty {
                Keychain.set(tok, for: Keychain.googleToken)
                lastTokenGen = s.tokenGen
            }
        }
        updateRate(s)
        status = s
        await refreshItems(force: false)
    }

    private func updateRate(_ s: EngineStatus) {
        let now = Date()
        defer { lastSample = (now, s.uploadDone) }
        guard s.isUploading, !s.paused, let last = lastSample else {
            if !s.isUploading { uploadRate = 0 }
            return
        }
        let dt = now.timeIntervalSince(last.time)
        let db = Double(s.uploadDone - last.done)
        guard dt > 0.2, db >= 0 else { return }
        let r = db / dt
        uploadRate = uploadRate == 0 ? r : uploadRate * 0.7 + r * 0.3
    }

    func refreshItems(force: Bool) async {
        guard status.connected else { itemCount = nil; return }
        guard force || Date().timeIntervalSince(lastItemsRefresh) > 10 else { return }
        lastItemsRefresh = Date()
        if let items = try? await list("") { itemCount = items.count }
    }

    var driveSummary: String {
        let items = itemCount.map(Fmt.items) ?? "—"
        return "\(items) · \(Fmt.bytes(status.onMacBytes)) on Mac"
    }

    var uploadHeadline: String {
        let n = max(status.uploadList.count, status.pendingUploads)
        let files = n == 1 ? "1 file" : "\(n) files"
        if status.paused { return "Paused · \(files) waiting" }
        let left = status.uploadBytes - status.uploadDone
        if uploadRate > 1, left > 0 {
            return "Uploading \(files) · \(Fmt.duration(Double(left) / uploadRate)) left"
        }
        return "Uploading \(files)"
    }

    // MARK: Helpers

    /// Runs an action, keeping `working` and `message` up to date.
    func run(_ action: @MainActor @escaping () async throws -> Void) async {
        working = true
        message = nil
        messageKind = nil
        defer { working = false }
        do { try await action() } catch {
            message = (error as? EngineError)?.message ?? error.localizedDescription
            messageKind = (error as? EngineError)?.kind
        }
    }

    // MARK: Open at login

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "Couldn't change Open at login: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }
}

/// Minimal "any JSON value" for small replies with mixed types.
struct AnyCodable: Decodable {
    let value: Any?
    var string: String? { value as? String }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i }
        else if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = s }
        else { value = nil }
    }
}
