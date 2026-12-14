import SwiftUI
import UniformTypeIdentifiers

struct FilesTab: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [FileItem] = []
    @State private var selection: FileItem.ID?
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    @State private var confirmDelete: FileItem?
    @State private var versionsFor: FileItem?
    @State private var viewMode: ViewMode = .grid
    @State private var sortMode: SortMode = .name
    @State private var dropTargeted = false

    enum ViewMode: String, CaseIterable {
        case grid, list
        var icon: String { self == .grid ? "square.grid.2x2" : "list.bullet" }
    }

    enum SortMode: String, CaseIterable {
        case name = "Name"
        case modified = "Date"
        case size = "Size"
    }

    private var path: String {
        get { model.browsePath }
    }

    private var sortedItems: [FileItem] {
        items.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir }
            switch sortMode {
            case .name:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .modified:
                return (a.modified ?? .distantPast) > (b.modified ?? .distantPast)
            case .size:
                return a.size > b.size
            }
        }
    }

    private var folders: [FileItem] { sortedItems.filter(\.isDir) }
    private var files: [FileItem] { sortedItems.filter { !$0.isDir } }
    private var selected: FileItem? { items.first { $0.id == selection } }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                toolbar
                Divider().overlay(Theme.border)
                if !model.status.connected {
                    VStack(spacing: 12) {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                            .font(.system(size: 30))
                            .foregroundStyle(Color.white.opacity(0.35))
                        Text("Connect the drive to browse your files.")
                            .foregroundStyle(Color.white.opacity(0.6))
                        GlassPillButton(title: "Connect", icon: "bolt.fill", prominent: true) {
                            Task { await model.connect() }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if sortedItems.isEmpty && !loading {
                    emptyState
                } else {
                    if viewMode == .grid {
                        gridContent
                    } else {
                        listContent
                    }
                }
                if let error {
                    ErrorLine(text: error)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                }
            }
            .background(Theme.canvas)

            // Floating Liquid Glass action bar when an item is selected
            if let s = selected {
                floatingSelectionBar(for: s)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Drag-and-drop overlay
            if dropTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accent.opacity(0.10)))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "lock.doc.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(Theme.accent)
                            Text("Drop to encrypt & upload to Sealdrive")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(20)
                        .liquidGlassSurface(cornerRadius: 16)
                    )
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.82), value: selection)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            model.handleDrop(providers: providers)
            return true
        }
        .task(id: "\(model.browsePath)|\(model.status.connected)") { await load() }
        .onChange(of: query) { _ in Task { await load() } }
        .onDeleteCommand { if let s = selected { confirmDelete = s } }
        .alert("Delete “\(confirmDelete?.name ?? "")”?", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let item = confirmDelete { Task { await delete(item) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It moves to Recently Deleted, where you can restore it for 30 days.")
        }
        .sheet(item: $versionsFor) { item in
            VersionsSheet(item: item) { Task { await load() } }.environmentObject(model)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { goUp() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(path.isEmpty || !query.isEmpty ? Color.white.opacity(0.25) : Color.white.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .disabled(path.isEmpty || !query.isEmpty)
            .help("Back")

            breadcrumb

            Spacer(minLength: 8)

            // OpenMount "10 items · 0 B on Mac" summary pill
            HStack(spacing: 6) {
                Text(query.isEmpty ? Fmt.items(items.count) : "\(items.count) found")
                    .foregroundStyle(Color.white.opacity(0.65))
                Text("·").foregroundStyle(Color.white.opacity(0.35))
                Text("\(Fmt.bytes(model.finder.onMacBytes)) on Mac")
                    .foregroundStyle(model.finder.onMacBytes == 0 ? Theme.green : Color.white.opacity(0.85))
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.06)))

            // Search box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.45))
                TextField("Filter files…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .frame(width: 165)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))

            // Sort menu
            Menu {
                ForEach(SortMode.allCases, id: \.self) { m in
                    Button {
                        sortMode = m
                    } label: {
                        if sortMode == m {
                            Label(m.rawValue, systemImage: "checkmark")
                        } else {
                            Text(m.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(sortMode.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.8))
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(Color.white.opacity(0.07)))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Grid / List Liquid Glass toggle
            HStack(spacing: 2) {
                ForEach(ViewMode.allCases, id: \.self) { mode in
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) { viewMode = mode }
                    } label: {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(viewMode == mode ? Theme.inkDark : Color.white.opacity(0.62))
                            .frame(width: 28, height: 24)
                            .background(Capsule().fill(viewMode == mode ? Theme.lightCard : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .help(mode == .grid ? "Grid view" : "List view")
                }
            }
            .padding(2.5)
            .liquidGlassCapsule()

            Button { pickFilesToUpload(model: model) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .help("Drop / upload files")

            Button { Task { await load() } } label: {
                if loading {
                    ProgressView().controlSize(.mini).frame(width: 28, height: 28)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
            }
            .buttonStyle(.plain)
            .help("Refresh")
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            Button("Sealdrive") {
                model.browsePath = ""
                query = ""
                selection = nil
            }
            .buttonStyle(.plain)
            .font(.system(size: 14, weight: path.isEmpty ? .bold : .medium))
            .foregroundStyle(path.isEmpty ? .white : Color.white.opacity(0.62))

            let parts = path.split(separator: "/").map(String.init)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.35))
                Button(part) {
                    model.browsePath = parts[0...i].joined(separator: "/")
                    query = ""
                    selection = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: i == parts.count - 1 ? .bold : .medium))
                .foregroundStyle(i == parts.count - 1 ? .white : Color.white.opacity(0.62))
            }
        }
        .lineLimit(1)
    }

    // MARK: Grid View (OpenMount + Tactile Folder Cards + #F3F5F7 File Cards)

    private var gridContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !folders.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("FOLDERS")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(Color.white.opacity(0.40))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 165, maximum: 220), spacing: 14)], spacing: 14) {
                            ForEach(folders) { item in
                                TactileFolderCard(
                                    name: item.name,
                                    subtitle: (item.offline ?? false) ? "Kept on Mac" : "0 B on Mac",
                                    isOffline: item.offline ?? false,
                                    isSelected: selection == item.id
                                ) {
                                    primary(item)
                                }
                                .onTapGesture { selection = item.id }
                                .contextMenu { itemMenu(for: item) }
                            }
                        }
                    }
                }

                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("FILES")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(Color.white.opacity(0.40))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 175, maximum: 230), spacing: 12)], spacing: 12) {
                            ForEach(files) { item in
                                FileBentoCard(item: item, isSelected: selection == item.id) {
                                    primary(item)
                                }
                                .onTapGesture { selection = item.id }
                                .contextMenu { itemMenu(for: item) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, selected == nil ? 28 : 84)
        }
        .onTapGesture { selection = nil }
    }

    // MARK: List View (OpenMount Screenshot 1 style — crisp rows + vibrant blue pill selection)

    private var listContent: some View {
        ScrollView {
            VStack(spacing: 4) {
                // Column header
                HStack(spacing: 12) {
                    Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Size").frame(width: 82, alignment: .trailing)
                    Text("Modified").frame(width: 136, alignment: .trailing)
                    Text("On Mac").frame(width: 96, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.42))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                ForEach(sortedItems) { item in
                    let isSel = selection == item.id
                    HStack(spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isSel ? .white : (item.isDir ? Theme.folderColors(for: item.name).top : Color.white.opacity(0.75)))
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if !query.isEmpty {
                                    Text((item.path as NSString).deletingLastPathComponent)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(isSel ? Color.white.opacity(0.78) : Color.white.opacity(0.45))
                                        .lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(item.isDir ? "—" : Fmt.bytes(item.size))
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(isSel ? .white.opacity(0.92) : Color.white.opacity(0.58))
                            .frame(width: 82, alignment: .trailing)

                        Text(Fmt.date(item.modified))
                            .font(.system(size: 11.5))
                            .foregroundStyle(isSel ? .white.opacity(0.85) : Color.white.opacity(0.48))
                            .frame(width: 136, alignment: .trailing)

                        onMacCell(item, selected: isSel)
                            .frame(width: 96, alignment: .trailing)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSel ? Theme.accent : Color.white.opacity(0.025))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { primary(item) }
                    .onTapGesture { selection = item.id }
                    .contextMenu { itemMenu(for: item) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, selected == nil ? 28 : 84)
        }
        .onTapGesture { selection = nil }
    }

    @ViewBuilder
    private func onMacCell(_ item: FileItem, selected: Bool) -> some View {
        if item.offline ?? false {
            Badge(text: "Offline", filled: true, tone: selected ? .neutral : .green, icon: "checkmark")
        } else if item.isDir {
            Text("—").font(.system(size: 12)).foregroundStyle(selected ? .white.opacity(0.7) : Color.white.opacity(0.35))
        } else if let n = item.onMac, n > 0 {
            Text(Fmt.bytes(n))
                .font(.system(size: 11.5, design: .rounded))
                .foregroundStyle(selected ? .white.opacity(0.88) : Color.white.opacity(0.55))
        } else {
            Text("Online")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(selected ? .white.opacity(0.85) : Color.white.opacity(0.45))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.06)))
        }
    }

    // MARK: Floating Liquid Glass Selection Bar

    private func floatingSelectionBar(for item: FileItem) -> some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: fileIcon(item.name, isDir: item.isDir))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text(item.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .frame(maxWidth: 160, alignment: .leading)
                }
                .padding(.trailing, 4)

                Divider().frame(height: 16).overlay(Color.white.opacity(0.15))

                GlassPillButton(title: item.isDir ? "Open" : "Open", icon: "arrow.up.right.square") {
                    primary(item)
                }
                GlassPillButton(title: "Finder", icon: "folder") {
                    model.reveal(item.path)
                }
                GlassPillButton(
                    title: (item.offline ?? false) ? "Online Only" : "Keep Offline",
                    icon: (item.offline ?? false) ? "icloud" : "arrow.down.circle"
                ) {
                    Task { await setOffline(item, !(item.offline ?? false)) }
                }
                if !item.isDir {
                    GlassPillButton(title: "Versions", icon: "clock.arrow.circlepath") {
                        versionsFor = item
                    }
                }
                Button {
                    confirmDelete = item
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Theme.danger.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .help("Delete")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .liquidGlassCapsule()
            .shadow(color: .black.opacity(0.42), radius: 18, y: 8)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: query.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 32))
                .foregroundStyle(Color.white.opacity(0.28))
            Text(query.isEmpty ? "This folder is empty" : "No files match “\(query)”")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
            if query.isEmpty {
                Text("Drag files anywhere here to encrypt them on your Mac and upload.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.45))
                GlassPillButton(title: "Drop File", icon: "plus", prominent: true) {
                    pickFilesToUpload(model: model)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func itemMenu(for item: FileItem) -> some View {
        Button(item.isDir ? "Open Folder" : "Open") { primary(item) }
        Button("Show in Finder") { model.reveal(item.path) }
        Divider()
        Button((item.offline ?? false) ? "Stop Keeping on This Mac" : "Keep on This Mac") {
            Task { await setOffline(item, !(item.offline ?? false)) }
        }
        if !item.isDir {
            Button("Versions…") { versionsFor = item }
        }
        Divider()
        Button("Delete…", role: .destructive) { confirmDelete = item }
    }

    private func primary(_ item: FileItem) {
        if item.isDir {
            query = ""
            selection = nil
            model.browsePath = item.path
        } else {
            model.open(item.path)
        }
    }

    private func goUp() {
        selection = nil
        model.browsePath = (model.browsePath as NSString).deletingLastPathComponent
    }

    private func load() async {
        guard model.status.connected else { items = []; return }
        loading = true
        defer { loading = false }
        do {
            let q = query.trimmingCharacters(in: .whitespaces)
            if q.isEmpty {
                items = try await model.list(model.browsePath)
            } else {
                items = try await model.search(q, limit: 200)
            }
            error = nil
        } catch let e as EngineError where e.kind == "notFound" && !model.browsePath.isEmpty {
            model.browsePath = ""
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func delete(_ item: FileItem) async {
        do {
            try await model.delete(item.path)
            items.removeAll { $0.id == item.id }
            if selection == item.id { selection = nil }
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func setOffline(_ item: FileItem, _ keep: Bool) async {
        do {
            try await model.setOffline(item.path, keep: keep)
            await load()
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}

/// Earlier versions of one file, from Google Drive's revision history.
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.soft)
                        .frame(width: 38, height: 38)
                    Image(systemName: fileIcon(item.name, isDir: false))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Versions of “\(item.name)”")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Google Drive keeps earlier versions for 30 days, or up to 100 versions.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 170)
            } else if versions.isEmpty {
                Text("No earlier versions yet.")
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity, minHeight: 170)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(versions) { v in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Fmt.date(v.modified))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text("\(Fmt.relative(v.modified)) · \(Fmt.bytes(v.size))")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                }
                                Spacer()
                                if v.current {
                                    Badge(text: "Current", filled: true, tone: .green, icon: "checkmark")
                                } else {
                                    GlassPillButton(title: "Save Copy") {
                                        Task { await restore(v, asCopy: true) }
                                    }
                                    .disabled(busy)
                                    GlassPillButton(title: "Restore", prominent: true) {
                                        Task { await restore(v, asCopy: false) }
                                    }
                                    .disabled(busy)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .darkBentoCard(cornerRadius: 12)
                        }
                    }
                }
                .frame(minHeight: 200, maxHeight: 280)
            }
            if let done {
                Label(done, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.green)
                    .font(.system(size: 12, weight: .medium))
            }
            ErrorLine(text: error)
            HStack {
                Spacer()
                GlassPillButton(title: "Done", prominent: true) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
        .task { await load() }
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
