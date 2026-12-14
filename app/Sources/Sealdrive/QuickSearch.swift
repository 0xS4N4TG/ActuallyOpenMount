import AppKit
import Combine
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
    private var sizeWatch: Any?

    /// Width of the bar, and the top edge it hangs from (like Spotlight,
    /// a fifth of the way down the screen).
    static let width: CGFloat = 680

    @MainActor
    init(model: AppModel) {
        vm = QuickSearchModel(app: model)
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: QuickSearchView.barHeight),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // the glass draws its own
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingController(rootView: QuickSearchView(vm: vm))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        contentViewController = host
        vm.close = { [weak self] in self?.hide() }
        // Grow and shrink with the results, keeping the bar where it is, so
        // empty space never catches clicks meant for the windows behind.
        sizeWatch = vm.$results.combineLatest(vm.$note).sink { [weak self] results, note in
            DispatchQueue.main.async { self?.fit(results: results.count, note: note != nil) }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var canBecomeKey: Bool { true }

    @MainActor
    func toggle() {
        if isVisible { hide() } else { present() }
    }

    private func fit(results: Int, note: Bool) {
        let h = QuickSearchView.height(results: results, note: note)
        var f = frame
        let top = f.maxY
        f.size = NSSize(width: Self.width, height: h)
        f.origin.y = top - h
        setFrame(f, display: true, animate: false)
    }

    @MainActor
    private func present() {
        vm.query = ""
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let top = f.maxY - f.height * 0.2
            setFrame(NSRect(x: f.midX - Self.width / 2, y: top - QuickSearchView.barHeight,
                            width: Self.width, height: QuickSearchView.barHeight), display: false)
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

/// Spotlight-style search: a Liquid Glass capsule with the field, and the
/// results in a second glass panel below that merges with it as you type.
struct QuickSearchView: View {
    @ObservedObject var vm: QuickSearchModel
    @FocusState private var focused: Bool

    static let barHeight: CGFloat = 60
    static let rowHeight: CGFloat = 48
    static let maxRows = 8

    static func height(results: Int, note: Bool) -> CGFloat {
        if results > 0 {
            return barHeight + 10 + CGFloat(min(results, maxRows)) * rowHeight + 16
        }
        return note ? barHeight + 10 + 56 : barHeight
    }

    var body: some View {
        GlassGroup(spacing: 10) {
            VStack(spacing: 10) {
                searchBar
                if !vm.results.isEmpty {
                    resultsPanel
                } else if let note = vm.note {
                    Text(note)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .liquidGlassSurface(cornerRadius: 22)
                }
            }
        }
        .frame(width: QuickSearchPanel.width, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { focused = true }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search Sealdrive", text: $vm.query)
                .textFieldStyle(.plain)
                .font(.system(size: 22))
                .focused($focused)
            if !vm.query.isEmpty {
                Button {
                    vm.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 22)
        .frame(height: Self.barHeight)
        .liquidGlassCapsule()
    }

    private var resultsPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(vm.results.enumerated()), id: \.element.id) { i, item in
                        row(item, selected: i == vm.selected)
                            .id(i)
                            .onTapGesture { vm.selected = i; vm.openSelected() }
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.never)
            .onChange(of: vm.selected) { i in proxy.scrollTo(i) }
        }
        .frame(height: CGFloat(min(vm.results.count, Self.maxRows)) * Self.rowHeight + 16)
        .liquidGlassSurface(cornerRadius: 24)
    }

    private func row(_ item: FileItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                .font(.system(size: 18))
                .foregroundStyle(selected ? Color.white : (item.isDir ? Color.accentColor : .secondary))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(folder(of: item.path))
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : .secondary)
            }
            Spacer()
            if selected {
                Text(item.isDir ? "Show in Finder" : "Open")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.85))
            } else if !item.isDir {
                Text(Fmt.bytes(item.size))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .foregroundStyle(selected ? Color.white : .primary)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
    }

    private func folder(of path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "Sealdrive" : "Sealdrive › " + dir.replacingOccurrences(of: "/", with: " › ")
    }
}
