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
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .darkAqua)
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
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.white.opacity(0.55))
                    .font(.system(size: 18, weight: .medium))
                TextField("Search Sealdrive…", text: $vm.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white)
                    .focused($focused)
                Text("⌃⌥O")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .foregroundStyle(Color.white.opacity(0.65))
                    .liquidGlassCapsule()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider().overlay(Theme.border)

            if vm.results.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "lock.doc.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.accent)
                    Text(vm.note ?? "Type to search everything in Sealdrive.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(Array(vm.results.enumerated()), id: \.element.id) { i, item in
                                row(item, selected: i == vm.selected)
                                    .id(i)
                                    .onTapGesture { vm.selected = i; vm.openSelected() }
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: vm.selected) { i in proxy.scrollTo(i) }
                }
            }

            Divider().overlay(Theme.border)

            HStack(spacing: 14) {
                Text("↑↓ move").foregroundStyle(Color.white.opacity(0.48))
                Text("↵ open").foregroundStyle(Color.white.opacity(0.48))
                Text("⌘↵ reveal in Finder").foregroundStyle(Color.white.opacity(0.48))
                Spacer()
                Text("Sealdrive")
                    .foregroundStyle(Theme.accent)
                    .fontWeight(.bold)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .frame(width: 560, height: 380)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.canvas.opacity(0.92))
        )
        .liquidGlassSurface(cornerRadius: 20)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .preferredColorScheme(.dark)
        .onAppear { focused = true }
    }

    private func row(_ item: FileItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.20) : Color.white.opacity(0.08))
                    .frame(width: 30, height: 30)
                Image(systemName: fileIcon(item.name, isDir: item.isDir))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(selected ? .white : Theme.accent)
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Text(folder(of: item.path))
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.white.opacity(0.82) : Color.white.opacity(0.48))
            }
            Spacer()
            if !item.isDir {
                Text(Fmt.bytes(item.size))
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(selected ? Color.white.opacity(0.82) : Color.white.opacity(0.42))
            }
            if selected {
                Text("↵")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(selected ? .white : Color.white.opacity(0.92))
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(selected ? Theme.accent : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func folder(of path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "Sealdrive" : "Sealdrive › " + dir.replacingOccurrences(of: "/", with: " › ")
    }
}
