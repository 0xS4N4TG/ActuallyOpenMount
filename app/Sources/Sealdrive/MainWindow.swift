import SwiftUI

/// The main window. A native split view: on macOS 26 the sidebar floats as
/// Liquid Glass and the toolbar's controls are glass, with no painted
/// backgrounds fighting the system material. Light and dark mode both work.
struct MainWindowView: View {
    @EnvironmentObject var model: AppModel
    var openSearch: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.phase == .ready {
                NavigationSplitView {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
                } detail: {
                    detail
                        .id(model.tab)
                        .transition(.opacity)
                        .toolbar { toolbar }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.tab)
            } else {
                OnboardingView()
            }
        }
        .tint(Palette.accent)
        .frame(minWidth: 780, minHeight: 520)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.tab {
        case .drive: DriveTab(openSearch: openSearch)
        case .files: FilesTab()
        case .offline: OfflineTab()
        case .deleted: DeletedTab()
        case .settings: SettingsTab()
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: openSearch) {
                Label("Search", systemImage: "magnifyingglass")
            }
            .help("Search your drive (⌃⌥O)")
            .disabled(!model.status.connected)

            Button {
                pickFilesToUpload(model: model, into: model.tab == .files ? model.browsePath : "")
            } label: {
                Label("Add Files", systemImage: "plus")
            }
            .help("Encrypt files and add them to Lockling")
            .disabled(!model.status.connected)

            if model.status.connected && model.finder.state == .on {
                Button {
                    model.openDrive()
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                }
                .help("Show Lockling in Finder")
            }
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    private var selection: Binding<WindowTab?> {
        Binding(
            get: { model.tab },
            set: { tab in
                guard let tab else { return }
                if tab == .files { model.browsePath = "" }
                model.tab = tab
            }
        )
    }

    var body: some View {
        List(selection: selection) {
            Section("Lockling") {
                Label("Overview", systemImage: "gauge.with.dots.needle.33percent")
                    .tag(WindowTab.drive)
                Label("Files", systemImage: "externaldrive")
                    .badge(model.itemCount ?? 0)
                    .tag(WindowTab.files)
                Label("Kept on This Mac", systemImage: "arrow.down.circle")
                    .tag(WindowTab.offline)
                Label("Recently Deleted", systemImage: "trash")
                    .tag(WindowTab.deleted)
            }
            Section {
                Label("Settings", systemImage: "gearshape")
                    .tag(WindowTab.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            StatusFooter()
                .padding(12)
        }
    }
}

/// The sidebar's bottom line: space on this Mac, and a word about the
/// connection only when something needs saying.
private struct StatusFooter: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let problem {
                Text(problem)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            Text("\(Fmt.bytes(model.finder.onMacBytes)) on this Mac")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: problem)
    }

    private var problem: String? {
        let s = model.status
        if !s.connected { return model.working ? "Reconnecting…" : "Offline" }
        if s.paused { return "Uploads paused" }
        return nil
    }
}

// MARK: - Overview

struct DriveTab: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var counts = FolderCounts.shared
    var openSearch: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var folders: [FileItem] {
        model.rootItems.filter(\.isDir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var recent: [FileItem] {
        model.rootItems
            .filter { !$0.isDir }
            .sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            .prefix(5)
            .map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !model.status.connected || model.finder.state != .on {
                    lockedHeader
                }

                if model.integrityAlarm {
                    IntegrityWarning()
                        .padding(18)
                        .liquidGlassSurface(cornerRadius: 22)
                }

                if model.status.connected {
                    HStack(alignment: .top, spacing: 16) {
                        FolderDropCard(wide: true)
                            .frame(maxWidth: .infinity)
                        if model.status.isUploading {
                            UploadCard()
                                .frame(maxWidth: .infinity)
                                .transition(Motion.slide(.trailing, reduceMotion))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    if !folders.isEmpty { folderGrid }

                    HStack(alignment: .top, spacing: 16) {
                        StorageCard()
                            .frame(maxWidth: .infinity)
                        StatisticsCard()
                            .frame(maxWidth: .infinity)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    if !recent.isEmpty { recentCard }
                }

                privacy

                if let msg = model.messageKind == "tampered" ? nil : (model.message ?? model.status.lastError), !msg.isEmpty {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule()
                        .transition(.opacity)
                }
            }
            .padding(22)
            .animation(Motion.spring(reduceMotion), value: model.status.isUploading)
            .animation(Motion.spring(reduceMotion), value: model.status.connected)
        }
        .navigationTitle("Overview")
        .navigationSubtitle(model.status.connected ? model.driveSummary : "")
    }

    private var lockedHeader: some View {
        HStack(spacing: 14) {
            AppLogo(size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("Lockling")
                    .font(.title2.weight(.semibold))
                Text(model.status.connected ? "Turn Lockling on in Finder to see your files there."
                                            : "Locked. Unlock to see your files.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !model.status.connected {
                Button("Unlock") { Task { await model.connect() } }
                    .glassButton(prominent: true)
                    .disabled(model.working)
            } else {
                Button("Turn On in Finder") { Task { await model.addToFinder() } }
                    .glassButton(prominent: true)
            }
        }
        .padding(18)
        .liquidGlassSurface(cornerRadius: 22)
    }

    private var folderGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Folders").font(.headline)
                Text(folders.count == 1 ? "1 folder" : "\(folders.count) folders")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Show All") {
                    model.browsePath = ""
                    model.tab = .files
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 14)], spacing: 14) {
                ForEach(folders.prefix(10)) { f in
                    TactileFolderCard(name: f.name,
                                      subtitle: counts.text[f.path] ?? "Folder",
                                      isOffline: f.offline ?? false,
                                      compact: true,
                                      onOpen: { model.navigateToFolder(f.path) })
                        .simultaneousGesture(TapGesture().onEnded { model.navigateToFolder(f.path) })
                        .task { await counts.load(f.path, model: model) }
                        .contextMenu {
                            Button("Open") { model.navigateToFolder(f.path) }
                            Button("Show in Finder") { model.reveal(f.path) }
                        }
                }
            }
        }
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recently changed").font(.headline)
            ForEach(recent) { item in
                Button {
                    model.reveal(item.path)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: fileIcon(item.name, isDir: false))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(item.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if let m = item.modified {
                            Text(Fmt.relative(m))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show in Finder")
            }
        }
        .padding(20)
        .liquidGlassSurface(cornerRadius: 22)
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Files and names are encrypted on this Mac before upload.", systemImage: "lock")
            Label("Google stores only encrypted data, in your own Drive.", systemImage: "icloud.slash")
            Label("Your key stays in this Mac's keychain. Nobody else has it.", systemImage: "key")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

// MARK: - Integrity warning

/// Shown when files in Google Drive don't match Sealdrive's signed list:
/// swapped for another file, rolled back to an older version, deleted, or
/// added from outside. Sealdrive refuses to open those files.
struct IntegrityWarning: View {
    @EnvironmentObject var model: AppModel
    @State private var confirming = false

    private var problems: [IntegrityProblem] { model.status.integrity?.problemList ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Some files in Google Drive were changed outside Lockling",
                  systemImage: "exclamationmark.shield.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(model.messageKind == "tampered"
                 ? "Lockling's signed list of your files was changed or replaced with an older one, so Lockling stays locked. This can mean someone with access to your Google account tampered with it."
                 : "Lockling won't open these files, because they don't match what this Mac last saved. Someone may have swapped them or put back an older version.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(problems.prefix(8), id: \.self) { p in
                LabeledContent {
                    Text(label(p.kind)).foregroundStyle(.secondary)
                } label: {
                    Text(p.name).lineLimit(1).truncationMode(.middle)
                }
            }
            if problems.count > 8 {
                Text("and \(problems.count - 8) more").foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("If you changed these yourself, for example by restoring an old version in Google Drive, you can keep them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Trust Current Files…") { confirming = true }
                    .disabled(model.working)
            }
        }
        .confirmationDialog("Trust the files in Google Drive as they are now?", isPresented: $confirming) {
            Button("Trust Current Files", role: .destructive) { Task { await model.trustCurrentFiles() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lockling will lock, sign a new list from what is in Google Drive now, and unlock again. Only do this if you know why the files changed.")
        }
    }

    private func label(_ kind: String) -> String {
        switch kind {
        case "changed": return "changed"
        case "missing": return "missing"
        case "unknown": return "added outside Lockling"
        default: return kind
        }
    }
}

// MARK: - Kept on this Mac

/// Only what's kept: a searchable, multi-select list with Stop Keeping,
/// and Add… to choose more. Finder's Keep Downloaded does the same.
struct OfflineTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var paths: [String] = []
    @State private var details: [String: FileItem] = [:]
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var loading = false
    @State private var progress: String?
    @State private var error: String?
    @State private var adding = false

    private var shown: [String] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let sorted = paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        Group {
            if !model.status.connected {
                EmptyState(title: "Lockling is locked", systemImage: "lock",
                           text: "Unlock it to choose what stays on this Mac.") {
                    Button("Unlock") { Task { await model.connect() } }
                        .glassButton(prominent: true)
                }
            } else if paths.isEmpty && !loading {
                EmptyState(title: "Nothing kept on this Mac", systemImage: "arrow.down.circle",
                           text: "Kept items stay downloaded, for flights and slow Wi-Fi.") {
                    Button("Add…") { adding = true }
                        .glassButton(prominent: true)
                }
            } else {
                list
            }
        }
        .navigationTitle("Kept on This Mac")
        .navigationSubtitle(paths.isEmpty ? "" : (paths.count == 1 ? "1 item" : "\(paths.count) items"))
        .searchable(text: $query, placement: .toolbar, prompt: "Search kept items")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    stopKeeping(selection)
                } label: {
                    Label("Stop Keeping", systemImage: "minus.circle")
                }
                .help("Stop keeping the selected items on this Mac")
                .disabled(selection.isEmpty || progress != nil)

                Button {
                    adding = true
                } label: {
                    Label("Add…", systemImage: "plus.circle")
                }
                .help("Choose items to keep on this Mac")
                .disabled(!model.status.connected || progress != nil)
            }
        }
        .safeAreaInset(edge: .bottom) { footer }
        .animation(Motion.spring(reduceMotion), value: paths)
        .task(id: model.status.connected) { await load() }
        .sheet(isPresented: $adding) {
            KeepPickerSheet(alreadyKept: Set(paths)) { chosen in
                keep(chosen)
            }
            .environmentObject(model)
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(shown, id: \.self) { path in
                KeptRow(path: path, item: details[path])
                    .tag(path)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button(ids.count == 1 ? "Stop Keeping on This Mac" : "Stop Keeping \(ids.count) Items") { stopKeeping(ids) }
                Button("Show in Finder") { reveal(ids) }
            }
        } primaryAction: { ids in
            reveal(ids)
        }
        .onDeleteCommand { stopKeeping(selection) }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if let progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progress).monospacedDigit()
                }
                .transition(.opacity)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .transition(.opacity)
            }
            Text("In Finder, right-click an item and choose Keep Downloaded to do the same.")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .animation(.easeOut(duration: 0.2), value: progress)
    }

    private func load() async {
        guard model.status.connected else { return }
        loading = true
        defer { loading = false }
        do {
            let p = try await model.offline()
            paths = p
            selection.formIntersection(p)
            error = nil
            await loadDetails(p)
        } catch {
            if error is CancellationError { return }
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    /// Sizes and kinds, by listing each parent folder once (up to 40).
    private func loadDetails(_ p: [String]) async {
        let parents = Array(Set(p.map { ($0 as NSString).deletingLastPathComponent })).prefix(40)
        var found: [String: FileItem] = [:]
        for parent in parents {
            guard let items = try? await model.list(parent) else { continue }
            for item in items where p.contains(item.path) { found[item.path] = item }
        }
        details = found
    }

    private func stopKeeping(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        run(Array(ids), keep: false)
    }

    private func keep(_ chosen: [String]) {
        guard !chosen.isEmpty else { return }
        run(chosen, keep: true)
    }

    /// Four at a time; keeping downloads each item now, which can take a while.
    private func run(_ targets: [String], keep: Bool) {
        Task {
            var done = 0
            var failed = 0
            var lastError: Error?
            let verb = keep ? "Keeping" : "Stopping"
            progress = "\(verb) 0 of \(targets.count)…"
            var queue = targets[...]
            await withTaskGroup(of: Error?.self) { group in
                func next() -> Bool {
                    guard let path = queue.popFirst() else { return false }
                    group.addTask { @MainActor in
                        do { try await model.setOffline(path, keep: keep); return nil } catch { return error }
                    }
                    return true
                }
                for _ in 0..<4 { _ = next() }
                for await e in group {
                    done += 1
                    if let e { failed += 1; lastError = e }
                    progress = "\(verb) \(done) of \(targets.count)…"
                    _ = next()
                }
            }
            progress = nil
            if let lastError {
                let why = (lastError as? EngineError)?.message ?? lastError.localizedDescription
                error = failed == 1 ? why : "\(failed) items didn't change. \(why)"
            } else {
                error = nil
            }
            if !keep { selection.subtract(targets) }
            await load()
        }
    }

    private func reveal(_ ids: Set<String>) {
        let list = Array(ids)
        if list.count == 1 { model.reveal(list[0]); return }
        Task {
            var urls: [URL] = []
            for p in list { if let u = await model.url(for: p) { urls.append(u) } }
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        }
    }
}

private struct KeptRow: View {
    var path: String
    var item: FileItem?

    var body: some View {
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        HStack(spacing: 10) {
            Image(systemName: fileIcon(name, isDir: item?.isDir ?? (name as NSString).pathExtension.isEmpty))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(dir.isEmpty ? "Lockling" : "Lockling › " + dir.replacingOccurrences(of: "/", with: " › "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if let item, !item.isDir {
                Text(Fmt.bytes(item.size))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
                .help("Kept on this Mac")
        }
        .padding(.vertical, 2)
    }
}

/// Add… for Kept on This Mac: search the whole drive or browse folders,
/// tick items, then keep them all.
struct KeepPickerSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var alreadyKept: Set<String>
    var onKeep: ([String]) -> Void

    @State private var folder = ""
    @State private var query = ""
    @State private var items: [FileItem] = []
    @State private var chosen: Set<String> = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keep on This Mac").font(.title3.weight(.semibold))
                    Text("Choose files or folders to keep downloaded.")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search Lockling", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .liquidGlassCapsule()
                if query.isEmpty {
                    HStack(spacing: 6) {
                        Button {
                            folder = (folder as NSString).deletingLastPathComponent
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .buttonStyle(.plain)
                        .disabled(folder.isEmpty)
                        .help("Enclosing folder")
                        Text(folder.isEmpty ? "Lockling" : "Lockling › " + folder.replacingOccurrences(of: "/", with: " › "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .font(.callout)
                }
            }
            .padding(20)

            Divider()

            ZStack {
                List {
                    ForEach(items) { item in
                        row(item)
                    }
                }
                .listStyle(.inset)
                if items.isEmpty && !loading {
                    Text(query.isEmpty ? "This folder is empty." : "Nothing matches “\(query)”.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxHeight: .infinity)

            Divider()

            HStack {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else {
                    Text(chosen.isEmpty ? "Nothing chosen" : (chosen.count == 1 ? "1 chosen" : "\(chosen.count) chosen"))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Keep") {
                    onKeep(Array(chosen))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .glassButton(prominent: true)
                .disabled(chosen.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 520, height: 500)
        .tint(Palette.accent)
        .task(id: "\(folder)|\(query)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    private func row(_ item: FileItem) -> some View {
        let kept = alreadyKept.contains(item.path)
        let on = kept || chosen.contains(item.path)
        return HStack(spacing: 10) {
            CheckBox(checked: on) { toggle(item) }
                .disabled(kept)
                .opacity(kept ? 0.5 : 1)
            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if kept {
                    Text("Already kept").font(.caption).foregroundStyle(.secondary)
                } else if !query.isEmpty {
                    let dir = (item.path as NSString).deletingLastPathComponent
                    Text(dir.isEmpty ? "Lockling" : dir)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if !item.isDir {
                Text(Fmt.bytes(item.size))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else if query.isEmpty {
                Button {
                    folder = item.path
                } label: {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open folder")
                .accessibilityLabel("Open \(item.name)")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if item.isDir && query.isEmpty { folder = item.path } }
        .simultaneousGesture(TapGesture().onEnded { if !kept { toggle(item) } })
    }

    private func toggle(_ item: FileItem) {
        if chosen.contains(item.path) { chosen.remove(item.path) } else { chosen.insert(item.path) }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let q = query.trimmingCharacters(in: .whitespaces)
            let list = q.isEmpty ? try await model.list(folder) : try await model.search(q, limit: 200)
            guard !Task.isCancelled else { return }
            items = list.sorted { a, b in
                a.isDir != b.isDir ? a.isDir : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            error = nil
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Recently Deleted

struct DeletedTab: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [DeletedItem] = []
    @State private var error: String?
    @State private var loading = false
    @State private var confirmForever: DeletedItem?

    var body: some View {
        Group {
            if !model.status.connected {
                EmptyState(title: "Lockling is locked", systemImage: "lock", text: "Unlock it to see deleted files.")
            } else if items.isEmpty && !loading {
                EmptyState(title: "Nothing deleted", systemImage: "trash", text: "Deleted files stay here for 30 days.")
            } else {
                List {
                    Section {
                        ForEach(items) { item in
                            HStack(spacing: 10) {
                                Image(systemName: fileIcon(item.name, isDir: item.isDir))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("Deleted \(Fmt.relative(item.deletedAt)) · removed for good \(Fmt.relative(item.expiresAt))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Restore") { Task { await restore(item) } }
                                    .glassButton()
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button("Restore") { Task { await restore(item) } }
                                Divider()
                                Button("Delete Now…", role: .destructive) { confirmForever = item }
                            }
                        }
                    } footer: {
                        Text("Items are removed for good 30 days after you delete them. Right-click an item to delete it now.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await load() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(loading || !model.status.connected)
            }
        }
        .overlay(alignment: .bottom) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(10)
            }
        }
        .task(id: model.status.connected) { await load() }
        .alert("Delete “\(confirmForever?.name ?? "")” now?", isPresented: Binding(
            get: { confirmForever != nil }, set: { if !$0 { confirmForever = nil } })) {
            Button("Delete Now", role: .destructive) {
                if let item = confirmForever { Task { await forever(item) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It can't be brought back after this.")
        }
    }

    private func load() async {
        guard model.status.connected else { items = []; return }
        loading = true
        defer { loading = false }
        do { items = try await model.trash(); error = nil } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func restore(_ item: DeletedItem) async {
        do {
            try await model.restoreDeleted(item.id)
            withAnimation(.easeOut(duration: 0.25)) { items.removeAll { $0.id == item.id } }
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func forever(_ item: DeletedItem) async {
        do { try await model.deleteForever(item.id); items.removeAll { $0.id == item.id } } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Empty state

/// The system empty state on macOS 14+, and the same layout on macOS 13.
struct EmptyState<Actions: View>: View {
    var title: String
    var systemImage: String
    var text: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        if #available(macOS 14.0, *) {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                Text(text)
            } actions: {
                actions()
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
                Text(title).font(.title3.weight(.semibold))
                Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
                actions()
            }
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, systemImage: String, text: String) {
        self.init(title: title, systemImage: systemImage, text: text) { EmptyView() }
    }
}
