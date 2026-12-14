import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

enum FilesViewMode: String {
    case list, grid
}

enum FileSortKey: String, CaseIterable {
    case name, modified, size, onMac

    var title: String {
        switch self {
        case .name: return "Name"
        case .modified: return "Date Modified"
        case .size: return "Size"
        case .onMac: return "On This Mac"
        }
    }
}

/// Browse the drive inside the app, as a list or a grid of cards, with
/// the standard search field in the toolbar. Finder is the main way to use
/// the drive; this view adds search, versions and Keep on This Mac.
struct FilesTab: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var counts = FolderCounts.shared
    @AppStorage("filesViewMode") private var viewMode: FilesViewMode = .list
    @AppStorage("filesSortKey") private var sortKey: FileSortKey = .name
    @AppStorage("filesSortAscending") private var ascending = true
    @AppStorage("filesFoldersFirst") private var foldersFirst = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var items: [FileItem] = []
    @State private var selection: Set<FileItem.ID> = []
    @State private var anchor: FileItem.ID?
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    @State private var confirmDelete: [FileItem] = []
    /// What is happening right now ("Deleting 26 items…"), shown with a spinner.
    @State private var busy: String?
    @State private var versionsFor: FileItem?
    @State private var dropTargeted = false
    @State private var window: NSWindow?
    @State private var keyMonitor: Any?

    // MARK: Rows

    private var rows: [FileItem] {
        let sorted = items.sorted { a, b in
            let r = compare(a, b, by: sortKey)
            if r == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return ascending ? r == .orderedAscending : r == .orderedDescending
        }
        return foldersFirst ? sorted.filter(\.isDir) + sorted.filter { !$0.isDir } : sorted
    }

    private func compare(_ a: FileItem, _ b: FileItem, by key: FileSortKey) -> ComparisonResult {
        func cmp<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult { x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame) }
        switch key {
        case .name: return a.name.localizedStandardCompare(b.name)
        case .modified: return cmp(a.modifiedKey, b.modifiedKey)
        case .size: return cmp(a.size, b.size)
        case .onMac: return cmp(a.onMacKey, b.onMacKey)
        }
    }

    /// The table's header sort, kept in step with the Sort menu.
    private var tableSort: Binding<[KeyPathComparator<FileItem>]> {
        Binding(
            get: {
                var c: KeyPathComparator<FileItem>
                switch sortKey {
                case .name: c = KeyPathComparator(\FileItem.name, comparator: .localizedStandard)
                case .modified: c = KeyPathComparator(\FileItem.modifiedKey)
                case .size: c = KeyPathComparator(\FileItem.size)
                case .onMac: c = KeyPathComparator(\FileItem.onMacKey)
                }
                c.order = ascending ? .forward : .reverse
                return [c]
            },
            set: { new in
                guard let c = new.first else { return }
                let kp = c.keyPath
                if kp == \FileItem.modifiedKey as PartialKeyPath<FileItem> { sortKey = .modified }
                else if kp == \FileItem.size as PartialKeyPath<FileItem> { sortKey = .size }
                else if kp == \FileItem.onMacKey as PartialKeyPath<FileItem> { sortKey = .onMac }
                else { sortKey = .name }
                ascending = c.order == .forward
            }
        )
    }

    private var selectedItems: [FileItem] { rows.filter { selection.contains($0.id) } }

    private var title: String {
        if !query.isEmpty { return "Search" }
        return model.browsePath.isEmpty ? "Files" : (model.browsePath as NSString).lastPathComponent
    }

    private var subtitle: String {
        if loading && items.isEmpty { return "Loading…" }
        if !selection.isEmpty { return "\(selection.count) of \(items.count) selected" }
        return Fmt.items(items.count)
    }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            if model.status.isUploading {
                UploadSection(height: 48)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                    .transition(Motion.slide(.top, reduceMotion))
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { dropHighlight }
                .overlay {
                    FileDropCatcher(isTargeted: $dropTargeted, enabled: model.status.connected) { urls in
                        model.handleDrop(urls, into: model.browsePath)
                    }
                }
        }
        .animation(Motion.spring(reduceMotion), value: model.status.isUploading)
        .animation(Motion.spring(reduceMotion), value: viewMode)
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        // The selection bar only fades. It sits over the list, so nothing
        // under it moves when it comes and goes.
        .overlay(alignment: .bottom) {
            bottomBar
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selection.isEmpty)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: error)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: busy)
        }
        .background(WindowReader { w in
            window = w
            if w != nil {
                QuickLookController.shared.attach(to: w)
                QuickLookController.shared.onStatus = { text, failed in
                    if failed { busy = nil; error = text } else { busy = text }
                }
            }
        })
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: $query, placement: .toolbar, prompt: "Search Lockling")
        .toolbar { toolbar }
        // One load per folder, connection or (debounced) query change.
        .task(id: "\(model.browsePath)|\(model.status.connected)|\(query)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            await load()
        }
        // New files show up once their copy or upload is done.
        .onChange(of: model.dropFiles.filter(\.saved).count) { _ in Task { await load() } }
        .onChange(of: model.status.isUploading) { up in if !up { Task { await load() } } }
        .onChange(of: model.browsePath) { _ in selection = []; anchor = nil }
        .onChange(of: selection) { _ in QuickLookController.shared.update(quickLookURLs) }
        .onAppear(perform: installKeys)
        .onDisappear(perform: removeKeys)
        .alert(deleteTitle, isPresented: Binding(
            get: { !confirmDelete.isEmpty }, set: { if !$0 { confirmDelete = [] } })) {
            Button("Delete", role: .destructive) {
                let targets = confirmDelete
                Task { await delete(targets) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmDelete.count == 1
                 ? "It moves to Recently Deleted, where you can restore it for 30 days."
                 : "They move to Recently Deleted, where you can restore them for 30 days.")
        }
        .sheet(item: $versionsFor) { item in
            VersionsSheet(item: item) { Task { await load() } }.environmentObject(model)
        }
    }

    private var deleteTitle: String {
        confirmDelete.count == 1 ? "Delete “\(confirmDelete[0].name)”?" : "Delete \(confirmDelete.count) items?"
    }

    @ViewBuilder
    private var content: some View {
        let rows = self.rows
        if !model.status.connected {
            EmptyState(title: "Lockling is locked", systemImage: "lock",
                       text: "Unlock it to browse your files.") {
                Button("Unlock") { Task { await model.connect() } }
                    .glassButton(prominent: true)
            }
        } else if rows.isEmpty && !loading {
            if query.isEmpty {
                EmptyState(title: model.browsePath.isEmpty ? "No files yet" : "This folder is empty",
                           systemImage: "externaldrive",
                           text: "Drag files here or into Lockling in Finder. They're encrypted on this Mac first.")
            } else {
                EmptyState(title: "No results", systemImage: "magnifyingglass",
                           text: "Nothing in Lockling matches “\(query)”.")
            }
        } else {
            VStack(spacing: 0) {
                selectionHeader(rows)
                Divider()
                Group {
                    if viewMode == .grid {
                        grid(rows)
                    } else {
                        table(rows)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    // MARK: Select-all header

    private func selectionHeader(_ rows: [FileItem]) -> some View {
        let all = !rows.isEmpty && selection.count == rows.count
        let some = !selection.isEmpty && !all
        return HStack(spacing: 10) {
            CheckBox(checked: all, mixed: some) {
                selection = all || some ? [] : Set(rows.map(\.id))
            }
            .help(all || some ? "Deselect all" : "Select all")
            Text(selection.isEmpty ? Fmt.items(rows.count) : "\(selection.count) selected")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
            if loading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.leading, viewMode == .list ? 13 : 18)
        .padding(.trailing, 16)
        .padding(.vertical, 7)
        // A fixed height and no animation: the header is always there and
        // only its words change, so the table under it never shifts.
        .frame(height: 32)
        .transaction { $0.animation = nil }
    }

    // MARK: List

    private func table(_ rows: [FileItem]) -> some View {
        Table(rows, selection: $selection, sortOrder: tableSort) {
            TableColumn("") { item in
                CheckBox(checked: selection.contains(item.id)) { toggle(item.id) }
            }
            .width(20)

            TableColumn("Name", value: \.name, comparator: .localizedStandard) { item in
                HStack(spacing: 8) {
                    Image(systemName: fileIcon(item.name, isDir: item.isDir))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.offline ?? false {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.secondary)
                            .help("Kept on this Mac")
                    }
                }
            }
            .width(min: 220, ideal: 340)

            TableColumn("Size", value: \.size) { item in
                Text(item.isDir ? "—" : Fmt.bytes(item.size))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 90)

            TableColumn("On This Mac", value: \.onMacKey) { item in
                Text(onMacText(item))
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 110)

            TableColumn("Date Modified", value: \.modifiedKey) { item in
                Text(item.modified.map { Fmt.relative($0) } ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 130)
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            itemMenu(ids)
        } primaryAction: { ids in
            openItems(ids)
        }
    }

    private func onMacText(_ item: FileItem) -> String {
        if item.isDir { return (item.offline ?? false) ? "Kept" : "—" }
        if item.offline ?? false { return "Kept" }
        let b = item.onMac ?? 0
        if b <= 0 { return "Online only" }
        return b >= item.size ? "Downloaded" : Fmt.bytes(b)
    }

    // MARK: Grid

    private func grid(_ rows: [FileItem]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 14)], spacing: 14) {
                ForEach(rows) { item in
                    gridCell(item, rows: rows)
                }
            }
            .padding(16)
            .padding(.bottom, 60) // room for the selection bar, always, so the grid never jumps
        }
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { selection = []; anchor = nil }
        )
    }

    private func gridCell(_ item: FileItem, rows: [FileItem]) -> some View {
        let selected = selection.contains(item.id)
        return Group {
            if item.isDir {
                TactileFolderCard(name: item.name,
                                  subtitle: counts.text[item.path] ?? "Folder",
                                  isOffline: item.offline ?? false,
                                  isSelected: selected,
                                  compact: true,
                                  onOpen: { primary(item) })
                    .task { await counts.load(item.path, model: model) }
            } else {
                FileBentoCard(item: item, isSelected: selected, onOpen: { primary(item) })
            }
        }
        .overlay(alignment: .bottomTrailing) {
            CheckBox(checked: selected, size: 18) { toggle(item.id) }
                .padding(12)
                .opacity(selected || !selection.isEmpty ? 1 : 0)
        }
        .simultaneousGesture(TapGesture().onEnded { click(item, rows: rows) })
        .contextMenu { itemMenu(selected ? selection : [item.id]) }
    }

    /// Finder-style clicks: plain selects one, ⌘ toggles, ⇧ extends.
    private func click(_ item: FileItem, rows: [FileItem]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            toggle(item.id)
            anchor = item.id
        } else if flags.contains(.shift), let anchor,
                  let a = rows.firstIndex(where: { $0.id == anchor }),
                  let b = rows.firstIndex(where: { $0.id == item.id }) {
            selection.formUnion(rows[min(a, b)...max(a, b)].map(\.id))
        } else {
            selection = [item.id]
            anchor = item.id
        }
    }

    private func toggle(_ id: FileItem.ID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                goUp()
            } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .help("Enclosing folder (⌘↑)")
            .disabled(model.browsePath.isEmpty || !query.isEmpty)
        }
        ToolbarItemGroup {
            Picker("View", selection: $viewMode) {
                Label("List", systemImage: "list.bullet").tag(FilesViewMode.list)
                Label("Grid", systemImage: "square.grid.2x2").tag(FilesViewMode.grid)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help("Show as list (⌘1) or grid (⌘2)")

            Menu {
                Picker("Sort By", selection: $sortKey) {
                    ForEach([FileSortKey.name, .modified, .size], id: \.self) { k in
                        Text(k.title).tag(k)
                    }
                }
                .pickerStyle(.inline)
                Picker("Order", selection: $ascending) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Folders on Top", isOn: $foldersFirst)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .help("Sort by")
        }
    }

    // MARK: Selection bar

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(busy).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .liquidGlassCapsule()
                .transition(.opacity)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule()
                    .transition(.opacity)
                    .onTapGesture { self.error = nil }
                    .help("Click to dismiss")
            }
            if !selection.isEmpty && model.status.connected {
                selectionBar
                    .transition(.opacity)
            }
        }
        .padding(14)
    }

    private var selectionBar: some View {
        let targets = selectedItems
        let allKept = !targets.isEmpty && targets.allSatisfy { $0.offline ?? false }
        return GlassGroup(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(selection.count) selected")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                Button(allKept ? "Stop Keeping" : "Keep on This Mac") {
                    Task { await setOffline(targets, !allKept) }
                }
                .glassButton()
                Button("Show in Finder") { reveal(targets) }
                    .glassButton()
                Button("Delete", role: .destructive) { confirmDelete = targets }
                    .glassButton()
                Button {
                    selection = []
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 14, height: 14)
                }
                .glassButton(circle: true)
                .help("Clear selection (Esc)")
                .accessibilityLabel("Clear selection")
            }
            .padding(6)
            .liquidGlassCapsule()
        }
        .transaction { $0.animation = nil } // the count changes in place, no morphing
    }

    // MARK: Menus and actions

    @ViewBuilder
    private func itemMenu(_ ids: Set<FileItem.ID>) -> some View {
        let targets = rows.filter { ids.contains($0.id) }
        if !targets.isEmpty {
            let one = targets.count == 1 ? targets[0] : nil
            Button(one.map { $0.isDir ? "Open Folder" : "Open" } ?? "Open \(targets.count) Items") { openItems(ids) }
            if targets.contains(where: { !$0.isDir }) {
                Button("Quick Look") { QuickLookController.shared.toggle(urls(targets)) }
            }
            Button("Show in Finder") { reveal(targets) }
            Divider()
            let allKept = targets.allSatisfy { $0.offline ?? false }
            Button(allKept ? "Stop Keeping on This Mac" : "Keep on This Mac") {
                Task { await setOffline(targets, !allKept) }
            }
            if let one, !one.isDir {
                Button("Versions…") { versionsFor = one }
            }
            Divider()
            Button(targets.count == 1 ? "Delete…" : "Delete \(targets.count) Items…", role: .destructive) {
                confirmDelete = targets
            }
        }
    }

    private func primary(_ item: FileItem) {
        if item.isDir {
            query = ""
            selection = []
            model.browsePath = item.path
        } else {
            model.open(item.path)
        }
    }

    private func openItems(_ ids: Set<FileItem.ID>) {
        let targets = rows.filter { ids.contains($0.id) }
        if targets.count == 1 { primary(targets[0]); return }
        for item in targets { model.open(item.path) }
    }

    private func goUp() {
        guard !model.browsePath.isEmpty, query.isEmpty else { return }
        selection = []
        model.browsePath = (model.browsePath as NSString).deletingLastPathComponent
    }

    private func urls(_ targets: [FileItem]) -> [URL] {
        targets.compactMap { model.localURL(for: $0.path) }
    }

    private var quickLookURLs: [URL] { urls(selectedItems) }

    /// Selects every item in Finder at once.
    private func reveal(_ targets: [FileItem]) {
        if targets.count == 1 { model.reveal(targets[0].path); return }
        Task {
            var found: [URL] = []
            for t in targets { if let u = await model.url(for: t.path) { found.append(u) } }
            if found.isEmpty { model.reveal(targets.first?.path ?? "") } else {
                NSWorkspace.shared.activateFileViewerSelecting(found)
            }
        }
    }

    private func load() async {
        guard model.status.connected else { items = []; return }
        loading = true
        defer { loading = false }
        do {
            let q = query.trimmingCharacters(in: .whitespaces)
            let new = q.isEmpty ? try await model.list(model.browsePath) : try await model.search(q, limit: 200)
            guard !Task.isCancelled else { return }
            items = new
            selection.formIntersection(Set(new.map(\.id)))
            error = nil
        } catch let e as EngineError where e.kind == "notFound" && !model.browsePath.isEmpty {
            error = "That folder no longer exists. Showing the top of Lockling."
            model.browsePath = ""
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    /// The rows leave the list at once; the engine then deletes them in
    /// one request. Anything that failed comes back with the reason.
    private func delete(_ targets: [FileItem]) async {
        guard !targets.isEmpty else { return }
        let ids = Set(targets.map(\.id))
        busy = targets.count == 1 ? "Deleting “\(targets[0].name)”…" : "Deleting \(targets.count) items…"
        error = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            items.removeAll { ids.contains($0.id) }
            selection.subtract(ids)
        }
        let failed = await model.delete(targets.map(\.path))
        busy = nil
        guard let first = failed.first else { return }
        await load() // puts back what is still there
        let why = (first.error as? EngineError)?.message ?? first.error.localizedDescription
        if targets.count == 1 {
            error = "Couldn't delete “\(targets[0].name)”. \(why)"
        } else {
            error = "\(failed.count) of \(targets.count) items couldn't be deleted. \(why)"
        }
    }

    private func setOffline(_ targets: [FileItem], _ keep: Bool) async {
        busy = keep ? "Keeping \(Fmt.items(targets.count)) on this Mac…" : "Updating \(Fmt.items(targets.count))…"
        let failed = await model.setOffline(targets.map(\.path), keep: keep)
        busy = nil
        if let first = failed.first {
            let why = (first.error as? EngineError)?.message ?? first.error.localizedDescription
            error = failed.count == 1 ? why : "\(failed.count) items didn't change. \(why)"
        }
        await load()
    }

    // MARK: Keyboard

    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            handleKey(e) ? nil : e
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        QuickLookController.shared.detach()
    }

    /// Finder's shortcuts. Returns true when the key was used.
    private func handleKey(_ e: NSEvent) -> Bool {
        guard let window, e.window === window, model.tab == .files, window.attachedSheet == nil else { return false }
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let editing = window.isEditingText
        let targets = selectedItems

        if mods == .command {
            switch key {
            case "f": window.focusSearch(); return true
            case "1": viewMode = .list; return true
            case "2": viewMode = .grid; return true
            case "r":
                guard !targets.isEmpty else { return false }
                reveal(targets); return true
            case "i":
                guard targets.count == 1, !targets[0].isDir else { return false }
                versionsFor = targets[0]; return true
            case "a":
                guard !editing else { return false }
                selection = Set(rows.map(\.id)); return true
            default: break
            }
            switch e.keyCode {
            case 126: goUp(); return true                                 // ⌘↑
            case 125: openItems(selection); return !targets.isEmpty        // ⌘↓
            case 51, 117:                                                  // ⌘⌫
                guard !editing, !targets.isEmpty else { return false }
                confirmDelete = targets; return true
            default: return false
            }
        }
        guard mods.isEmpty, !editing else { return false }
        switch e.keyCode {
        case 49:                                                           // space
            let files = targets.filter { !$0.isDir }
            guard !files.isEmpty || QuickLookController.shared.isShowing else { return false }
            QuickLookController.shared.toggle(urls(files)); return true
        case 36, 76:                                                       // return
            guard !targets.isEmpty else { return false }
            openItems(selection); return true
        case 53:                                                           // escape
            guard !selection.isEmpty else { return false }
            selection = []; return true
        default:
            return false
        }
    }

    // MARK: Drop highlight

    @ViewBuilder
    private var dropHighlight: some View {
        if dropTargeted {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.ink.opacity(0.6), lineWidth: 2)
                .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    Label("Drop to add to \(model.browsePath.isEmpty ? "Lockling" : (model.browsePath as NSString).lastPathComponent)",
                          systemImage: "arrow.down.doc")
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .liquidGlassCapsule()
                }
                .padding(6)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

extension FileItem {
    var modifiedKey: Date { modified ?? .distantPast }
    var onMacKey: Int64 { (offline ?? false) ? .max : (onMac ?? 0) }
}

// MARK: - Versions

/// Earlier versions of one file, from Google Drive's revision history: a
/// chart of each version's size over time, then restore actions.
struct VersionsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let item: FileItem
    var onRestored: () -> Void
    @State private var versions: [FileVersion] = []
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var done: String?

    private var chronological: [FileVersion] { versions.sorted { $0.modified < $1.modified } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: fileIcon(item.name, isDir: false))
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(versions.count == 1 ? "1 version" : "\(versions.count) versions")
                        .foregroundStyle(.secondary)
                }
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else if versions.count < 2 {
                EmptyState(title: "No earlier versions", systemImage: "clock.arrow.circlepath",
                           text: "When this file changes, Google Drive keeps the earlier versions for a while.")
                    .frame(minHeight: 200)
            } else {
                chart
                    .frame(height: 190)
                List {
                    ForEach(versions) { v in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Fmt.date(v.modified))
                                Text("\(Fmt.relative(v.modified)) · \(Fmt.bytes(v.size))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if v.current {
                                Text("Current")
                                    .foregroundStyle(.secondary)
                            } else {
                                Button("Save Copy") { Task { await restore(v, asCopy: true) } }
                                    .glassButton()
                                    .disabled(busy)
                                Button("Restore") { Task { await restore(v, asCopy: false) } }
                                    .glassButton(prominent: true)
                                    .disabled(busy)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 140, maxHeight: 220)
            }

            if let done {
                Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task { await load() }
    }

    /// One rounded column per version, by date; the current version is the
    /// accent colour and labelled.
    private var chart: some View {
        Chart(chronological) { v in
            BarMark(
                x: .value("Version", Fmt.date(v.modified)),
                y: .value("Size", Double(v.size)),
                width: .ratio(0.55)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(v.current ? AnyShapeStyle(Palette.ink.gradient)
                                       : AnyShapeStyle(Color.secondary.opacity(0.25)))
            .annotation(position: .top, spacing: 6) {
                Text(v.current ? "Current" : Fmt.bytes(v.size))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(v.current ? Palette.onInk : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        if v.current {
                            Capsule().fill(Palette.ink)
                        } else {
                            Capsule().fill(Color.secondary.opacity(0.12))
                        }
                    }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                AxisValueLabel {
                    if let d = value.as(Double.self) { Text(Fmt.bytes(Int64(d))) }
                }
            }
        }
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel().font(.caption2) }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { versions = try await model.versions(item.path) } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func restore(_ v: FileVersion, asCopy: Bool) async {
        busy = true
        defer { busy = false }
        do {
            let p = try await model.restoreVersion(item.path, id: v.id, asCopy: asCopy)
            done = asCopy ? "Saved as “\((p as NSString).lastPathComponent)”." : "Restored the version from \(Fmt.date(v.modified))."
            error = nil
            onRestored()
            await load()
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}
