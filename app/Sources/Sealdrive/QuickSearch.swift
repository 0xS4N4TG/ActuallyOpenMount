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
                // A newer keystroke cancels this search; that isn't an error.
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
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

    static let size = NSSize(width: 540, height: 360)

    @MainActor
    init(model: AppModel) {
        vm = QuickSearchModel(app: model)
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingController(rootView: QuickSearchView(vm: vm))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        contentViewController = host
        setContentSize(Self.size)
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
            setFrame(NSRect(x: f.midX - Self.size.width / 2, y: f.maxY - Self.size.height - f.height * 0.18,
                            width: Self.size.width, height: Self.size.height), display: false)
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

/// One clean card, like the site's "Quick search" mockup: a search box,
/// the results as plain rows with hairlines between, and a hint line.
struct QuickSearchView: View {
    @ObservedObject var vm: QuickSearchModel
    @FocusState private var focused: Bool
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.secondary)
                TextField("Search your drive", text: $vm.query)
                    .textFieldStyle(.plain)
                    .noFocusRing()
                    .font(.system(size: 17))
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
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Surface.wash))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Surface.line, lineWidth: 1))
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Group {
                if vm.results.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "lock.doc")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(vm.note ?? "Type to search everything in Lockling.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(vm.results.enumerated()), id: \.element.id) { i, item in
                                    row(item, selected: i == vm.selected)
                                        .id(i)
                                        .onTapGesture { vm.selected = i; vm.openSelected() }
                                    if i < vm.results.count - 1 {
                                        Hairline().padding(.leading, 50).padding(.trailing, 14)
                                    }
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.bottom, 6)
                        }
                        .scrollIndicators(.never)
                        .onChange(of: vm.selected) { i in proxy.scrollTo(i) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.15), value: vm.results.isEmpty)

            Hairline()

            HStack(spacing: 14) {
                Text("↑↓ move")
                Text("↵ open")
                Text("⌘↵ show in Finder")
                Spacer()
                Text("⌃⌥O")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
        }
        .frame(width: QuickSearchPanel.size.width, height: QuickSearchPanel.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .cleanCard(radius: 14)
        .tint(Palette.accent)
        .onAppear { focused = true }
    }

    private func row(_ item: FileItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                .font(.system(size: 17, weight: item.isDir ? .regular : .light))
                .foregroundStyle(item.isDir ? Surface.folder : Color.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(folder(of: item.path))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer()
            if selected {
                Text(item.isDir ? "Show in Finder" : "Open")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            } else if !item.isDir {
                Text(Fmt.bytes(item.size))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Surface.selection)
                    .matchedGeometryEffect(id: "selection", in: highlight)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: selected)
        .contentShape(Rectangle())
    }

    private func folder(of path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "Lockling" : "Lockling › " + dir.replacingOccurrences(of: "/", with: " › ")
    }
}
