import Charts
import SwiftUI
import UniformTypeIdentifiers

/// Browse the drive inside the app: a native, sortable table with the
/// standard search field in the toolbar. Finder is the main way to use the
/// drive; this view adds search, versions and Keep on This Mac.
struct FilesTab: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [FileItem] = []
    @State private var selection: Set<FileItem.ID> = []
    @State private var sortOrder = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)]
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    @State private var confirmDelete: FileItem?
    @State private var versionsFor: FileItem?
    @State private var dropTargeted = false

    /// Folders first, then the chosen sort.
    private var rows: [FileItem] {
        let sorted = items.sorted(using: sortOrder)
        return sorted.filter(\.isDir) + sorted.filter { !$0.isDir }
    }

    private var title: String {
        if !query.isEmpty { return "Search" }
        return model.browsePath.isEmpty ? "Files" : (model.browsePath as NSString).lastPathComponent
    }

    var body: some View {
        Group {
            if !model.status.connected {
                EmptyState(title: "Sealdrive is locked", systemImage: "lock",
                           text: "Unlock it to browse your files.") {
                    Button("Unlock") { Task { await model.connect() } }
                        .glassButton(prominent: true)
                }
            } else if rows.isEmpty && !loading {
                if query.isEmpty {
                    EmptyState(title: model.browsePath.isEmpty ? "No files yet" : "This folder is empty",
                               systemImage: "externaldrive",
                               text: "Drag files here or into Sealdrive in Finder. They're encrypted on this Mac first.")
                } else {
                    EmptyState(title: "No results", systemImage: "magnifyingglass",
                               text: "Nothing in Sealdrive matches “\(query)”.")
                }
            } else {
                table
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: $query, placement: .toolbar, prompt: "Search Sealdrive")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    selection = []
                    model.browsePath = (model.browsePath as NSString).deletingLastPathComponent
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .help("Enclosing folder")
                .disabled(model.browsePath.isEmpty || !query.isEmpty)
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        Label("Drop to add to \(model.browsePath.isEmpty ? "Sealdrive" : title)", systemImage: "lock.fill")
                            .font(.headline)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .liquidGlassCapsule()
                    }
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule()
                    .padding(12)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            model.handleDrop(providers: providers)
            return true
        }
        // One load per folder, connection or (debounced) query change.
        .task(id: "\(model.browsePath)|\(model.status.connected)|\(query)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            await load()
        }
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

    private var subtitle: String {
        if loading { return "Loading…" }
        let n = rows.count
        return n == 1 ? "1 item" : "\(n) items"
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { item in
                HStack(spacing: 8) {
                    Image(systemName: fileIcon(item.name, isDir: item.isDir))
                        .foregroundStyle(item.isDir ? Color.accentColor : .secondary)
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

            TableColumn("Modified", value: \.modifiedKey) { item in
                Text(item.modified.map { Fmt.relative($0) } ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 130)
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            if let id = ids.first, let item = items.first(where: { $0.id == id }) {
                itemMenu(for: item)
            }
        } primaryAction: { ids in
            if let id = ids.first, let item = items.first(where: { $0.id == id }) { primary(item) }
        }
        .onDeleteCommand {
            if let id = selection.first, let item = items.first(where: { $0.id == id }) { confirmDelete = item }
        }
    }

    private func onMacText(_ item: FileItem) -> String {
        if item.isDir { return (item.offline ?? false) ? "Kept" : "—" }
        if item.offline ?? false { return "Kept" }
        let b = item.onMac ?? 0
        if b <= 0 { return "Online only" }
        return b >= item.size ? "Downloaded" : Fmt.bytes(b)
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
            selection = []
            model.browsePath = item.path
        } else {
            model.open(item.path)
        }
    }

    private func load() async {
        guard model.status.connected else { items = []; return }
        loading = true
        defer { loading = false }
        do {
            let q = query.trimmingCharacters(in: .whitespaces)
            items = q.isEmpty ? try await model.list(model.browsePath) : try await model.search(q, limit: 200)
            error = nil
        } catch let e as EngineError where e.kind == "notFound" && !model.browsePath.isEmpty {
            error = "That folder no longer exists. Showing the top of Sealdrive."
            model.browsePath = ""
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func delete(_ item: FileItem) async {
        do {
            try await model.delete(item.path)
            items.removeAll { $0.id == item.id }
            selection.remove(item.id)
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
                Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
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
            .foregroundStyle(v.current ? AnyShapeStyle(Color.accentColor.gradient)
                                       : AnyShapeStyle(Color.secondary.opacity(0.25)))
            .annotation(position: .top, spacing: 6) {
                Text(v.current ? "Current" : Fmt.bytes(v.size))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(v.current ? Color.white : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        if v.current {
                            Capsule().fill(Color.accentColor)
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
