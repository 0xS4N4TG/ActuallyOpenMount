import AppKit
import SwiftUI

@MainActor
final class QuickSearchModel: ObservableObject {
    @Published var query = "" { didSet { schedule() } }
    @Published var results: [FileItem] = []
    @Published var selected = 0
    @Published var note: String?
    let app: AppModel
    var close: () -> Void = {}
    private var task: Task<Void, Never>?

    init(app: AppModel) { self.app = app }

    private func schedule() {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = []; selected = 0; note = nil; return }
        task = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            do {
                let r = try await app.search(q, limit: 12)
                guard !Task.isCancelled else { return }
                results = r
                selected = 0
                note = r.isEmpty ? "No files match “\(q)”." : nil
            } catch {
                results = []
                note = app.status.connected ? (error as? EngineError)?.message ?? error.localizedDescription
                                            : "Connect the drive to search it."
            }
        }
    }

    func move(_ d: Int) {
        guard !results.isEmpty else { return }
        selected = min(max(0, selected + d), results.count - 1)
    }

    func openSelected(reveal: Bool = false) {
        guard results.indices.contains(selected) else { return }
        let item = results[selected]
        if reveal || item.isDir { app.reveal(item.path) } else { app.open(item.path) }
        close()
    }
}

final class QuickSearchPanel: NSPanel {
    private let vm: QuickSearchModel
    private var monitor: Any?

    @MainActor
    init(model: AppModel) {
        vm = QuickSearchModel(app: model)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                   styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        contentViewController = NSHostingController(rootView: QuickSearchView(vm: vm))
        vm.close = { [weak self] in self?.hide() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var canBecomeKey: Bool { true }

    @MainActor
    func toggle() {
        if isVisible { hide() } else { present() }
    }

    @MainActor
    private func present() {
        vm.query = ""
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            setFrameOrigin(NSPoint(x: f.midX - frame.width / 2, y: f.maxY - frame.height - f.height * 0.18))
        }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.isKeyWindow else { return e }
            switch e.keyCode {
            case 125: self.vm.move(1); return nil          // down
            case 126: self.vm.move(-1); return nil         // up
            case 36, 76: self.vm.openSelected(reveal: e.modifierFlags.contains(.command)); return nil // return
            case 53: self.hide(); return nil               // escape
            default: return e
            }
        }
    }

    @MainActor
    func hide() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        Task { @MainActor in self.hide() }
    }
}

struct QuickSearchView: View {
    @ObservedObject var vm: QuickSearchModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 17))
                TextField("Search files…", text: $vm.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                Text("⌃⌥O")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            Divider()
            if vm.results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "lock.doc").font(.system(size: 26)).foregroundStyle(Theme.accent)
                    Text(vm.note ?? "Type to search everything in Sealdrive.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(vm.results.enumerated()), id: \.element.id) { i, item in
                                row(item, selected: i == vm.selected)
                                    .id(i)
                                    .onTapGesture { vm.selected = i; vm.openSelected() }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: vm.selected) { i in proxy.scrollTo(i) }
                }
            }
            Divider()
            HStack(spacing: 14) {
                Text("↑↓ to move").foregroundStyle(.secondary)
                Text("↵ to open").foregroundStyle(.secondary)
                Text("⌘↵ to show in Finder").foregroundStyle(.secondary)
                Spacer()
                Text("Sealdrive").foregroundStyle(Theme.accent).fontWeight(.semibold)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 16).padding(.vertical, 9)
        }
        .frame(width: 560, height: 380)
        .background(.regularMaterial)
        .onAppear { focused = true }
    }

    private func row(_ item: FileItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                .frame(width: 22)
                .foregroundStyle(selected ? Color.white : Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(folder(of: item.path)).font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            Spacer()
            if selected { Text("↵").font(.system(size: 12, weight: .semibold)) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.accent : Color.clear))
        .contentShape(Rectangle())
    }

    private func folder(of path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "Sealdrive" : "Sealdrive › " + dir.replacingOccurrences(of: "/", with: " › ")
    }
}
