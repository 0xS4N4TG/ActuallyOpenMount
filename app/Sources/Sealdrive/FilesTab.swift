import SwiftUI

struct FilesTab: View {
    @EnvironmentObject var model: AppModel
    @State private var path = ""
    @State private var items: [FileItem] = []
    @State private var selection: FileItem.ID?
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    @State private var confirmDelete: FileItem?
    @State private var versionsFor: FileItem?

    private var selected: FileItem? { items.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if !model.status.connected {
                VStack(spacing: 10) {
                    Text("Connect the drive to browse your files.").foregroundStyle(.secondary)
                    Button("Connect") { Task { await model.connect() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table
            }
            footer
        }
        .task(id: "\(path)|\(model.status.connected)") { await load() }
        .onChange(of: query) { _ in Task { await load() } }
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

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { goUp() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless).disabled(path.isEmpty || !query.isEmpty).help("Back")
            breadcrumb
            Spacer()
            TextField("Search files…", text: $query)
                .textFieldStyle(.roundedBorder).frame(width: 200)
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Refresh")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            Button("Sealdrive") { path = ""; query = "" }.buttonStyle(.borderless)
                .fontWeight(path.isEmpty ? .semibold : .regular)
            let parts = path.split(separator: "/").map(String.init)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.secondary)
                Button(part) { path = parts[0...i].joined(separator: "/"); query = "" }
                    .buttonStyle(.borderless)
                    .fontWeight(i == parts.count - 1 ? .semibold : .regular)
            }
        }
        .lineLimit(1)
        .font(.system(size: 13))
        .foregroundStyle(.primary)
    }

    private var table: some View {
        Table(items, selection: $selection) {
            TableColumn("Name") { item in
                HStack(spacing: 8) {
                    Image(systemName: fileIcon(item.name, isDir: item.isDir))
                        .foregroundStyle(item.isDir ? Theme.accent : .secondary).frame(width: 18)
                    Text(item.name).lineLimit(1)
                    if !query.isEmpty {
                        Text((item.path as NSString).deletingLastPathComponent)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .width(min: 220, ideal: 320)
            TableColumn("Size") { item in
                Text(item.isDir ? "—" : Fmt.bytes(item.size)).foregroundStyle(.secondary)
            }
            .width(80)
            TableColumn("Modified") { item in
                Text(Fmt.date(item.modified)).foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 150)
            TableColumn("On this Mac") { item in
                onMacCell(item)
            }
            .width(min: 90, ideal: 110)
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            if let id = ids.first, let item = items.first(where: { $0.id == id }) {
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
        } primaryAction: { ids in
            if let id = ids.first, let item = items.first(where: { $0.id == id }) { primary(item) }
        }
        .onDeleteCommand { if let s = selected { confirmDelete = s } }
    }

    @ViewBuilder
    private func onMacCell(_ item: FileItem) -> some View {
        if item.offline ?? false {
            Badge(text: "Offline", filled: true)
        } else if item.isDir {
            Text("—").foregroundStyle(.secondary)
        } else if let n = item.onMac, n > 0 {
            Text(Fmt.bytes(n)).foregroundStyle(.secondary)
        } else {
            Badge(text: "Online", filled: false)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if loading { ProgressView().controlSize(.small) }
            ErrorLine(text: error)
            Text(query.isEmpty ? Fmt.items(items.count) : "\(items.count) found")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            if let s = selected {
                if !s.isDir {
                    Button("Versions…") { versionsFor = s }
                }
                Button((s.offline ?? false) ? "Stop Keeping" : "Keep on This Mac") {
                    Task { await setOffline(s, !(s.offline ?? false)) }
                }
                Button("Delete…", role: .destructive) { confirmDelete = s }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func primary(_ item: FileItem) {
        if item.isDir {
            query = ""
            path = item.path
        } else {
            model.open(item.path)
        }
    }

    private func goUp() {
        path = (path as NSString).deletingLastPathComponent
    }

    private func load() async {
        guard model.status.connected else { items = []; return }
        loading = true
        defer { loading = false }
        do {
            let q = query.trimmingCharacters(in: .whitespaces)
            if q.isEmpty {
                items = try await model.list(path)
            } else {
                items = try await model.search(q, limit: 200)
            }
            error = nil
        } catch let e as EngineError where e.kind == "notFound" && !path.isEmpty {
            path = ""
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func delete(_ item: FileItem) async {
        do {
            try await model.delete(item.path)
            items.removeAll { $0.id == item.id }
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: fileIcon(item.name, isDir: false)).font(.system(size: 20)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Versions of “\(item.name)”").font(.system(size: 14, weight: .semibold))
                    Text("Google Drive keeps earlier versions for 30 days, or up to 100 versions.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            } else if versions.isEmpty {
                Text("No earlier versions yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List(versions) { v in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Fmt.date(v.modified)).font(.system(size: 12, weight: .medium))
                            Text(Fmt.relative(v.modified)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if v.current {
                            Badge(text: "Current", filled: true)
                        } else {
                            Button("Save a Copy") { Task { await restore(v, asCopy: true) } }.disabled(busy)
                            Button("Restore") { Task { await restore(v, asCopy: false) } }.disabled(busy)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .frame(minHeight: 200)
            }
            if let done { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.system(size: 12)) }
            ErrorLine(text: error)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 480)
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
