import AppKit
import Quartz
import SwiftUI

// MARK: - Motion

/// One set of motion for the whole app: short ease-out fades and size
/// changes, nothing that overshoots or pops. (Reduce Motion shortens them.)
enum Motion {
    static func spring(_ reduce: Bool) -> Animation {
        .easeOut(duration: reduce ? 0.12 : 0.18)
    }

    static func hover(_ reduce: Bool) -> Animation? {
        reduce ? nil : .easeOut(duration: 0.15)
    }

    /// A plain fade; the edge is ignored.
    static func slide(_ edge: Edge, _ reduce: Bool) -> AnyTransition {
        .opacity
    }
}

extension View {
    /// `.contentTransition(.numericText())` on macOS 14+, opacity before.
    @ViewBuilder
    func numericTransition() -> some View {
        if #available(macOS 14.0, *) {
            self.contentTransition(.numericText())
        } else {
            self.contentTransition(.opacity)
        }
    }
}

// MARK: - Checkbox

/// A rounded-square checkbox. `mixed` draws a minus, for "some selected".
struct CheckBox: View {
    var checked: Bool
    var mixed: Bool = false
    var size: CGFloat = 16
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(checked || mixed ? Palette.ink : Color.clear)
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .strokeBorder(checked || mixed ? Color.clear : Color.secondary.opacity(0.6), lineWidth: 1.25)
                // Always in the tree and only faded: inserting and removing
                // it (with a scale) made the box pop like a bubble, and the
                // minus-to-tick swap flickered.
                Image(systemName: mixed ? "minus" : "checkmark")
                    .font(.system(size: size * 0.6, weight: .bold))
                    .foregroundStyle(Palette.onInk)
                    .opacity(checked || mixed ? 1 : 0)
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle().inset(by: -4))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: checked || mixed)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(checked ? "Selected" : "Not selected")
    }
}

// MARK: - Neutral selection for tables and lists

/// Draws the selection of a SwiftUI `Table` or `List` (both are
/// NSTableViews underneath) in a neutral grey with rounded corners,
/// instead of the system accent colour.
///
/// Put it in the table's `.background`. It finds the NSTableView, turns the
/// system highlight off (`selectionHighlightStyle = .none`) and puts one
/// transparent view behind the rows that paints a rounded grey rectangle
/// for each selected row. Selection itself is untouched, so the keyboard
/// (arrows, ⇧, ⌘A), ⌘-click, context menus, double-click and sorting all
/// stay the table's own. `token` should change whenever the rows do.
struct NeutralTableSelection: NSViewRepresentable {
    var token: Int = 0
    var separators = false
    var rowHeight: CGFloat? = nil

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ v: Probe, context: Context) {
        v.separators = separators
        v.rowHeight = rowHeight
        v.token = token
        v.schedule()
    }

    final class Probe: NSView {
        var token = 0
        var separators = false
        var rowHeight: CGFloat?
        private weak var table: NSTableView?
        private var underlay: SelectionUnderlay?
        private var observers: [NSObjectProtocol] = []
        private var tries = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { schedule() }
        }

        func schedule() {
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        private func findTable() -> NSTableView? {
            func search(_ v: NSView) -> NSTableView? {
                if let t = v as? NSTableView { return t }
                for sub in v.subviews where sub !== self {
                    if let t = search(sub) { return t }
                }
                return nil
            }
            var up = superview
            var depth = 0
            while let v = up, depth < 10 {
                if let t = search(v) { return t }
                up = v.superview
                depth += 1
            }
            return nil
        }

        private func attach() {
            if table == nil || table?.window == nil { table = findTable() }
            guard let tv = table else {
                // The table may not exist yet; look again a few times.
                if tries < 20 {
                    tries += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.attach() }
                }
                return
            }
            configure(tv)
            underlay?.needsDisplay = true
        }

        private func configure(_ tv: NSTableView) {
            tv.selectionHighlightStyle = .none
            tv.focusRingType = .none
            tv.usesAlternatingRowBackgroundColors = false
            if let rowHeight, tv.rowHeight != rowHeight { tv.rowHeight = rowHeight }
            if underlay == nil || underlay?.superview !== tv {
                let u = SelectionUnderlay(table: tv)
                u.separators = separators
                tv.addSubview(u, positioned: .below, relativeTo: nil)
                underlay = u
                tv.postsFrameChangedNotifications = true
                let nc = NotificationCenter.default
                let redraw: (Notification) -> Void = { [weak self] _ in
                    guard let self, let tv = self.table else { return }
                    tv.selectionHighlightStyle = .none
                    self.underlay?.frame = tv.bounds
                    self.underlay?.needsDisplay = true
                }
                observers = [
                    nc.addObserver(forName: NSTableView.selectionDidChangeNotification, object: tv, queue: .main, using: redraw),
                    nc.addObserver(forName: NSView.frameDidChangeNotification, object: tv, queue: .main, using: redraw),
                    nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: tv.window, queue: .main, using: redraw),
                    nc.addObserver(forName: NSWindow.didResignKeyNotification, object: tv.window, queue: .main, using: redraw),
                ]
            }
            underlay?.separators = separators
            underlay?.frame = tv.bounds
        }

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            underlay?.removeFromSuperview()
        }
    }

    final class SelectionUnderlay: NSView {
        private weak var table: NSTableView?
        var separators = false
        init(table: NSTableView) {
            self.table = table
            super.init(frame: table.bounds)
            autoresizingMask = [.width, .height]
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let tv = table else { return }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                if separators {
                    // A hairline under each row (drawn here, because setting the
                    // table's own grid crashes SwiftUI's row views).
                    Surface.nsLine.setFill()
                    let visible = tv.rows(in: dirtyRect)
                    for r in visible.location..<(visible.location + visible.length) where r < tv.numberOfRows - 1 {
                        let rect = tv.rect(ofRow: r)
                        NSRect(x: rect.minX + 12, y: rect.maxY - 0.5, width: rect.width - 24, height: 1).fill()
                    }
                }
                let rows = tv.selectedRowIndexes
                guard !rows.isEmpty else { return }
                Surface.nsSelection.setFill()
                for r in rows {
                    let rect = tv.rect(ofRow: r)
                    guard rect.intersects(dirtyRect) else { continue }
                    NSBezierPath(roundedRect: rect.insetBy(dx: 6, dy: 1), xRadius: 7, yRadius: 7).fill()
                }
            }
        }
    }
}

// MARK: - File drops onto tables

/// A transparent AppKit view that takes file drags but lets every click,
/// scroll and right-click through.
///
/// A SwiftUI `.onDrop` on a `Table` never fires: SwiftUI puts its drop
/// target view *behind* the NSTableView, and AppKit gives a drag to the
/// frontmost view under the pointer that registered for the dragged type
/// (or its ancestors), so the table swallows it. AppKit's drag lookup
/// (`-[NSView _hitTest:dragTypes:]`) doesn't use `hitTest(_:)`, so this
/// view sits in front, returns nil from `hitTest` for mouse events, and
/// still receives the drag.
struct FileDropCatcher: NSViewRepresentable {
    @Binding var isTargeted: Bool
    var enabled: Bool = true
    var onDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.registerForDraggedTypes([.fileURL])
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.enabled = enabled
        v.onDrop = onDrop
        v.onTarget = { t in
            if isTargeted != t { isTargeted = t }
        }
    }

    final class CatcherView: NSView {
        var enabled = true
        var onDrop: ([URL]) -> Void = { _ in }
        var onTarget: (Bool) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func urls(_ info: NSDraggingInfo) -> [URL] {
            info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard enabled, !urls(sender).isEmpty else { return [] }
            onTarget(true)
            return .copy
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            enabled ? .copy : []
        }

        override func draggingExited(_ sender: NSDraggingInfo?) { onTarget(false) }
        override func draggingEnded(_ sender: NSDraggingInfo) { onTarget(false) }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            onTarget(false)
            let list = urls(sender)
            guard enabled, !list.isEmpty else { return false }
            onDrop(list)
            return true
        }
    }
}

// MARK: - Window access

/// Hands the hosting NSWindow to SwiftUI, for key handling and Quick Look.
struct WindowReader: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let v = ReaderView()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ v: ReaderView, context: Context) { v.onWindow = onWindow }

    final class ReaderView: NSView {
        var onWindow: (NSWindow?) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let w = window
            DispatchQueue.main.async { [weak self] in self?.onWindow(w) }
        }
    }
}

extension NSWindow {
    /// The toolbar's search field (from `.searchable`), if any.
    func findSearchField() -> NSSearchField? {
        func walk(_ v: NSView) -> NSSearchField? {
            if let s = v as? NSSearchField { return s }
            for sub in v.subviews { if let s = walk(sub) { return s } }
            return nil
        }
        if let items = toolbar?.items {
            for item in items {
                if let s = (item as? NSSearchToolbarItem)?.searchField { return s }
                if let v = item.view, let s = walk(v) { return s }
            }
        }
        return contentView?.superview.flatMap(walk)
    }

    /// Puts the cursor in the toolbar's search field (⌘F).
    func focusSearch() {
        if let item = toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first {
            item.beginSearchInteraction()
        } else if let field = findSearchField() {
            makeFirstResponder(field)
        }
    }

    /// True while the person is typing in a text field of this window.
    var isEditingText: Bool { firstResponder is NSText }
}

// MARK: - Quick Look

/// Space-bar Quick Look for drive items. The panel finds its controller in
/// the main window's responder chain, so this responder is put just after
/// the window while the Files view is on screen.
final class QuickLookController: NSResponder, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookController()
    private var urls: [URL] = []
    private weak var window: NSWindow?

    func attach(to window: NSWindow?) {
        guard let window, self.window !== window else { return }
        detach()
        self.window = window
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    func detach() {
        if let window, window.nextResponder === self { window.nextResponder = nextResponder }
        window = nil
    }

    var isShowing: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    /// Hears "Downloading … for Quick Look" while an online-only file is
    /// fetched (nil when done), or a failure (second argument true).
    var onStatus: ((String?, Bool) -> Void)?
    private var fetching = 0 // goes up with every fetch; an older one is ignored

    /// True for a file whose content isn't on this Mac yet (SF_DATALESS).
    static func isOnlineOnly(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && st.st_flags & 0x4000_0000 != 0
    }

    func toggle(_ urls: [URL]) {
        if isShowing {
            QLPreviewPanel.shared().orderOut(nil)
            return
        }
        if pendingFetch {
            // Space again while downloading: give up on the preview.
            fetching += 1
            pendingFetch = false
            onStatus?(nil, false)
            return
        }
        guard !urls.isEmpty else { return }
        // Quick Look given an online-only file shows an empty panel with
        // a spinner and no word about why. Download first, saying so,
        // then open the panel.
        let cold = urls.filter(Self.isOnlineOnly)
        guard !cold.isEmpty else { show(urls); return }
        fetching += 1
        let mine = fetching
        pendingFetch = true
        onStatus?(cold.count == 1 ? "Downloading “\(cold[0].lastPathComponent)” for Quick Look…"
                                  : "Downloading \(cold.count) files for Quick Look…", false)
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            for u in cold {
                // A coordinated read makes the system fetch the whole file.
                var err: NSError?
                NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: u, options: [], error: &err) { _ in }
                if let err { failure = err.localizedDescription; break }
            }
            DispatchQueue.main.async {
                guard mine == self.fetching else { return }
                self.pendingFetch = false
                if let failure {
                    self.onStatus?("Couldn't download the file for Quick Look. \(failure)", true)
                } else {
                    self.onStatus?(nil, false)
                    self.show(urls)
                }
            }
        }
    }

    private var pendingFetch = false

    private func show(_ urls: [URL]) {
        self.urls = urls
        let panel = QLPreviewPanel.shared()!
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    /// Follows the selection while the panel is open, like Finder.
    func update(_ urls: [URL]) {
        guard isShowing, !urls.isEmpty, urls != self.urls else { return }
        self.urls = urls
        QLPreviewPanel.shared().reloadData()
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        urls.indices.contains(index) ? urls[index] as NSURL : nil
    }
}

// MARK: - Folder item counts

/// How many items each folder holds, listed once and cached, for the
/// "16 FILES" line on folder cards.
@MainActor
final class FolderCounts: ObservableObject {
    static let shared = FolderCounts()
    @Published private(set) var text: [String: String] = [:]
    private var loadedAt: [String: Date] = [:]
    private var inFlight: Set<String> = []

    func load(_ path: String, model: AppModel) async {
        if let t = loadedAt[path], Date().timeIntervalSince(t) < 60 { return }
        guard !inFlight.contains(path), model.status.connected else { return }
        inFlight.insert(path)
        defer { inFlight.remove(path) }
        guard let items = try? await model.list(path) else { return }
        let dirs = items.filter(\.isDir).count
        let files = items.count - dirs
        let f = files == 1 ? "1 file" : "\(files) files"
        let d = dirs == 1 ? "1 folder" : "\(dirs) folders"
        let line: String
        if items.isEmpty { line = "Empty" } else if dirs == 0 { line = f } else if files == 0 { line = d } else { line = "\(f) · \(d)" }
        text[path] = line
        loadedAt[path] = Date()
    }
}
