import SwiftUI

/// The main window. A native split view: on macOS 26 the sidebar floats as
/// Liquid Glass and the toolbar's controls are glass, with no painted
/// backgrounds fighting the system material. Light and dark mode both work.
struct MainWindowView: View {
    @EnvironmentObject var model: AppModel
    var openSearch: () -> Void = {}

    var body: some View {
        Group {
            if model.phase == .ready {
                NavigationSplitView {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
                } detail: {
                    detail
                        .toolbar { toolbar }
                }
            } else {
                OnboardingView()
            }
        }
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
                pickFilesToUpload(model: model)
            } label: {
                Label("Add Files", systemImage: "plus")
            }
            .help("Encrypt files and add them to Sealdrive")
            .disabled(!model.status.connected)

            if model.status.connected && model.finder.state == .on {
                Button {
                    model.openDrive()
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                }
                .help("Show Sealdrive in Finder")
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
            Section("Sealdrive") {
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

/// The sidebar's bottom line: connection state and space on this Mac.
private struct StatusFooter: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text("\(Fmt.bytes(model.finder.onMacBytes)) on this Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        let s = model.status
        if !s.connected { return "Locked" }
        if s.paused { return "Uploads paused" }
        if s.isUploading { return "Uploading" }
        return "Up to date"
    }

    private var color: Color {
        let s = model.status
        if !s.connected { return .secondary }
        if s.paused { return .orange }
        if s.isUploading { return .accentColor }
        return .green
    }
}

// MARK: - Overview

struct DriveTab: View {
    @EnvironmentObject var model: AppModel
    var openSearch: () -> Void = {}

    private var recent: [FileItem] {
        model.rootItems
            .sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            .prefix(6)
            .map { $0 }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    AppLogo(size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sealdrive")
                            .font(.title2.weight(.semibold))
                        Text(model.status.connected ? model.driveSummary : "Locked. Unlock to see your files.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !model.status.connected {
                        Button("Unlock") { Task { await model.connect() } }
                            .glassButton(prominent: true)
                            .disabled(model.working)
                    } else if model.finder.state != .on {
                        Button("Turn On in Finder") { Task { await model.addToFinder() } }
                            .glassButton(prominent: true)
                    }
                }
                .padding(.vertical, 4)
            }

            if model.integrityAlarm {
                Section { IntegrityWarning() }
            }

            if model.status.isUploading {
                Section("Uploading") { UploadSection() }
            }

            Section("Storage") {
                if let a = model.account, a.limitBytes > 0 {
                    LabeledContent("Google Drive") {
                        Text("\(Fmt.bytes(a.usageBytes)) of \(Fmt.bytes(a.limitBytes))")
                            .monospacedDigit()
                    }
                    ProgressView(value: min(1, Double(a.usageBytes) / Double(a.limitBytes)))
                        .tint(Double(a.usageBytes) / Double(a.limitBytes) > 0.9 ? .orange : .accentColor)
                }
                LabeledContent("On this Mac") {
                    Text(Fmt.bytes(model.finder.onMacBytes))
                        .monospacedDigit()
                }
                Text("Files you haven't opened take no space here. Opened files stay until macOS needs the space, or you choose Remove Download in Finder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if model.status.connected && !recent.isEmpty {
                Section("Recently changed") {
                    ForEach(recent) { item in
                        Button {
                            if item.isDir {
                                model.navigateToFolder(item.path)
                                model.tab = .files
                            } else {
                                model.reveal(item.path)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: fileIcon(item.name, isDir: item.isDir))
                                    .foregroundStyle(item.isDir ? Color.accentColor : .secondary)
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
                    }
                }
            }

            Section("Privacy") {
                Label("Files and names are encrypted on this Mac before upload.", systemImage: "lock")
                Label("Google stores only encrypted data, in your own Drive.", systemImage: "icloud.slash")
                Label("Your key stays in this Mac's keychain. Nobody else has it.", systemImage: "key")
            }

            if let msg = model.messageKind == "tampered" ? nil : (model.message ?? model.status.lastError), !msg.isEmpty {
                Section {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overview")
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
            Label("Some files in Google Drive were changed outside Sealdrive",
                  systemImage: "exclamationmark.shield.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(model.messageKind == "tampered"
                 ? "Sealdrive's signed list of your files was changed or replaced with an older one, so Sealdrive stays locked. This can mean someone with access to your Google account tampered with it."
                 : "Sealdrive won't open these files, because they don't match what this Mac last saved. Someone may have swapped them or put back an older version.")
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
            Text("Sealdrive will lock, sign a new list from what is in Google Drive now, and unlock again. Only do this if you know why the files changed.")
        }
    }

    private func label(_ kind: String) -> String {
        switch kind {
        case "changed": return "changed"
        case "missing": return "missing"
        case "unknown": return "added outside Sealdrive"
        default: return kind
        }
    }
}

// MARK: - Kept on this Mac

struct OfflineTab: View {
    @EnvironmentObject var model: AppModel
    @State private var rows: [FileItem] = []
    @State private var pinned: Set<String> = []
    @State private var saving: Set<String> = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        Group {
            if !model.status.connected {
                EmptyState(title: "Sealdrive is locked", systemImage: "lock",
                           text: "Unlock it to choose what stays on this Mac.") {
                    Button("Unlock") { Task { await model.connect() } }
                        .glassButton(prominent: true)
                }
            } else if rows.isEmpty && !loading {
                EmptyState(title: "Nothing in Sealdrive yet", systemImage: "externaldrive", text: "Add files, then choose which to keep on this Mac.")
            } else {
                List {
                    Section {
                        ForEach(rows) { item in
                            OfflineRow(item: item,
                                       keep: pinned.contains(item.path),
                                       isSaving: saving.contains(item.path)) { keep in
                                Task { await toggle(item, keep) }
                            }
                        }
                    } footer: {
                        Text("Kept items download fully and stay here for flights and slow Wi-Fi. Everything else downloads when you open it. In Finder, Keep Downloaded does the same.")
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .padding(10)
                    }
                }
            }
        }
        .navigationTitle("Kept on This Mac")
        .navigationSubtitle(pinned.isEmpty ? "" : "\(pinned.count) kept")
        .task(id: model.status.connected) { await load() }
    }

    private func load() async {
        guard model.status.connected else { return }
        loading = true
        defer { loading = false }
        do {
            let p = try await model.offline()
            pinned = Set(p)
            var items = try await model.list("")
            let top = Set(items.map(\.path))
            for path in p where !top.contains(path) {
                items.append(FileItem(name: (path as NSString).lastPathComponent, path: path, isDir: true, size: 0,
                                      modified: nil, onMac: nil, offline: true))
            }
            rows = items
            error = nil
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func toggle(_ item: FileItem, _ keep: Bool) async {
        saving.insert(item.path)
        defer { saving.remove(item.path) }
        do {
            try await model.setOffline(item.path, keep: keep)
            if keep { pinned.insert(item.path) } else { pinned.remove(item.path) }
            error = nil
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}

struct OfflineRow: View {
    var item: FileItem
    var keep: Bool
    var isSaving: Bool = false
    var onChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                .foregroundStyle(item.isDir ? Color.accentColor : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isSaving { ProgressView().controlSize(.small) }
            Toggle("Keep on this Mac", isOn: Binding(get: { keep }, set: { onChange($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(isSaving)
                .help(keep ? "Stop keeping on this Mac" : "Keep on this Mac")
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        if isSaving { return "Downloading…" }
        if keep { return "Kept on this Mac" }
        let size = item.isDir ? "" : "\(Fmt.bytes(item.size)) · "
        return size + ((item.onMac ?? 0) > 0 ? "\(Fmt.bytes(item.onMac ?? 0)) downloaded" : "Online only")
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
                EmptyState(title: "Sealdrive is locked", systemImage: "lock", text: "Unlock it to see deleted files.")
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
