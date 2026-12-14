import AppKit
import FileProvider
import SwiftUI

// Phase 0 spike host app. It adds the domain and answers CHECK 4: can the
// app tell whether the user has turned the domain on in System Settings?

@main
struct SpikeApp: App {
    var body: some Scene {
        WindowGroup("Sealdrive phase 0 spike") { SpikeView().frame(width: 520, height: 420) }
    }
}

@MainActor
final class SpikeModel: ObservableObject {
    static let domain = NSFileProviderDomain(identifier: NSFileProviderDomainIdentifier("SealdriveSpike"), displayName: "SealdriveSpike")

    @Published var lines: [String] = []
    @Published var userEnabled = "unknown"
    @Published var probe = "unknown"
    @Published var userVisibleURL: URL?
    private var observer: NSObjectProtocol?

    init() {
        // Apple: observe NSFileProviderDomainDidChange to learn when domain
        // properties such as userEnabled change.
        observer = NotificationCenter.default.addObserver(forName: .NSFileProviderDomainDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.say("NSFileProviderDomainDidChange received")
                await self?.refresh()
            }
        }
    }

    func say(_ s: String) {
        let t = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        lines.insert("\(t)  \(s)", at: 0)
        NSLog("SealdriveSpike app: %@", s)
    }

    func addDomain() async {
        do {
            try await NSFileProviderManager.add(Self.domain)
            say("domain added")
        } catch { say("add failed: \(error)") }
        await refresh()
    }

    func removeDomain() async {
        do {
            try await NSFileProviderManager.remove(Self.domain)
            say("domain removed")
        } catch { say("remove failed: \(error)") }
        await refresh()
    }

    /// CHECK 4. Two signals: the domain's userEnabled flag as the system
    /// reports it, and whether a call that needs an enabled domain works
    /// (before consent it fails with NSFileProviderError -2011).
    func refresh() async {
        do {
            let domains = try await NSFileProviderManager.domains()
            if let d = domains.first(where: { $0.identifier == Self.domain.identifier }) {
                userEnabled = d.userEnabled ? "true" : "false"
                say("userEnabled = \(d.userEnabled), isDisconnected = \(d.isDisconnected)")
            } else {
                userEnabled = "no domain"
            }
        } catch { say("domains() failed: \(error)") }
        guard let m = NSFileProviderManager(for: Self.domain) else { probe = "no manager"; return }
        do {
            let url = try await m.getUserVisibleURL(for: .rootContainer)
            userVisibleURL = url
            try await m.signalEnumerator(for: .workingSet)
            probe = "works"
            say("getUserVisibleURL + signalEnumerator worked: \(url.path)")
        } catch {
            let e = error as NSError
            probe = "\(e.domain) \(e.code)"
            say("probe failed: \(e.domain) \(e.code) \(e.localizedDescription)")
        }
    }

    /// CHECK 3, app side: ask the system to download a file now.
    func requestDownload(_ name: String) async {
        guard let m = NSFileProviderManager(for: Self.domain) else { return }
        do {
            guard #available(macOS 14.0, *) else { say("requestDownloadForItem needs macOS 14"); return }
            try await m.requestDownloadForItem(withIdentifier: NSFileProviderItemIdentifier(name), requestedRange: nil)
            say("requestDownloadForItem(\(name)) accepted")
        } catch { say("requestDownloadForItem failed: \(error)") }
    }
}

struct SpikeView: View {
    @StateObject private var model = SpikeModel()
    @State private var name = "keep-test.txt"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Add domain") { Task { await model.addDomain() } }
                Button("Remove domain") { Task { await model.removeDomain() } }
                Button("Refresh status") { Task { await model.refresh() } }
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                }
            }
            Text("CHECK 4  userEnabled: \(model.userEnabled)    probe: \(model.probe)").font(.system(.body, design: .monospaced))
            HStack {
                TextField("file name", text: $name).frame(width: 200)
                Button("Request download") { Task { await model.requestDownload(name) } }
                if let url = model.userVisibleURL {
                    Button("Open in Finder") { NSWorkspace.shared.open(url) }
                }
            }
            List(model.lines, id: \.self) { Text($0).font(.system(size: 11, design: .monospaced)) }
        }
        .padding()
        .task { await model.refresh() }
    }
}
