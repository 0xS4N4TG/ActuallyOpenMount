import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.phase == .ready {
                TabView(selection: $model.tab) {
                    DriveTab().tabItem { Text("Drive") }.tag(WindowTab.drive)
                    FilesTab().tabItem { Text("Files") }.tag(WindowTab.files)
                    OfflineTab().tabItem { Text("Offline") }.tag(WindowTab.offline)
                    DeletedTab().tabItem { Text("Recently Deleted") }.tag(WindowTab.deleted)
                    SettingsTab().tabItem { Text("Settings") }.tag(WindowTab.settings)
                }
                .padding(.top, 8)
            } else {
                OnboardingView()
            }
        }
        .frame(minWidth: 640, minHeight: 440)
        .tint(Theme.accent)
    }
}

// MARK: - Drive

struct DriveTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                driveCard
                if model.integrityAlarm { IntegrityWarning() }
                if model.status.isUploading { UploadPanel() }
                DropZone()
                storageCard
                ErrorLine(text: model.messageKind == "tampered" ? nil : (model.message ?? model.status.lastError))
            }
            .padding(22)
        }
    }

    private var driveCard: some View {
        let s = model.status
        return HStack(spacing: 16) {
            Image(systemName: "externaldrive.fill")
                .font(.system(size: 34))
                .foregroundStyle(Theme.accent)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.soft))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Sealdrive").font(.system(size: 18, weight: .semibold))
                    Badge(text: s.connected ? "Connected" : "Ejected", filled: s.connected)
                }
                Text(s.connected ? model.driveSummary : "Connect to show the drive in Finder.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if let p = s.mountPoint, s.connected {
                    Text((p as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                if s.connected {
                    Button("Show in Finder") { model.openDrive() }
                    Button("Eject") { Task { await model.eject() } }.disabled(model.working)
                } else {
                    Button("Connect") { Task { await model.connect() } }
                        .buttonStyle(.borderedProminent).disabled(model.working)
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.15)))
    }

    private var storageCard: some View {
        let a = model.account
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Google Drive storage").font(.system(size: 12, weight: .semibold))
                Spacer()
                if let a { Text(a.email).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            if let a, a.limitBytes > 0 {
                ProgressView(value: min(1, Double(a.usageBytes) / Double(a.limitBytes)))
                Text("\(Fmt.bytes(a.usageBytes)) of \(Fmt.bytes(a.limitBytes)) used across your Google account")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else if let a {
                Text("\(Fmt.bytes(a.usageBytes)) used").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text("Files are encrypted on this Mac before upload. Google only stores scrambled data in the Sealdrive folder of your My Drive.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.06)))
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
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.warn)
            Text(model.messageKind == "tampered"
                 ? "Sealdrive's signed list of your files was changed or replaced with an older one, so the drive stays ejected. This can mean someone with access to your Google account tampered with it."
                 : "Sealdrive won't open these files, because they don't match what this Mac last saved. Someone may have swapped them or put back an older version.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(problems.prefix(8), id: \.self) { p in
                        HStack(spacing: 6) {
                            Text(p.name).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(label(p.kind)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    if problems.count > 8 {
                        Text("and \(problems.count - 8) more").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Text("If you changed these yourself, for example by restoring an old version in Google Drive, you can keep them.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Trust Current Files…") { confirming = true }.disabled(model.working)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.warn.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warn.opacity(0.35)))
        .confirmationDialog("Trust the files in Google Drive as they are now?", isPresented: $confirming) {
            Button("Trust Current Files", role: .destructive) { Task { await model.trustCurrentFiles() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sealdrive will eject the drive, sign a new list from what is in Google Drive now, and connect again. Only do this if you know why the files changed.")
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

// MARK: - Offline

struct OfflineTab: View {
    @EnvironmentObject var model: AppModel
    @State private var rows: [FileItem] = []
    @State private var pinned: Set<String> = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Offline folders").font(.system(size: 15, weight: .semibold))
                    Text("Keep a folder on this Mac so it opens without the internet. Everything else stays online and takes no space.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(pinned.count) offline").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            if !model.status.connected {
                notConnected
            } else {
                List(rows) { item in
                    OfflineRow(item: item, keep: pinned.contains(item.path)) { keep in
                        Task { await toggle(item, keep) }
                    }
                }
                .listStyle(.inset)
            }
            ErrorLine(text: error).padding(10)
        }
        .task(id: model.status.connected) { await load() }
    }

    private var notConnected: some View {
        VStack(spacing: 10) {
            Text("Connect the drive to choose offline folders.").foregroundStyle(.secondary)
            Button("Connect") { Task { await model.connect() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        guard model.status.connected else { return }
        loading = true
        defer { loading = false }
        do {
            let p = try await model.offline()
            pinned = Set(p)
            var items = try await model.list("")
            // Pinned items deeper in the tree are listed too.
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
    var onChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: fileIcon(item.name, isDir: item.isDir))
                .font(.system(size: 16)).foregroundStyle(Theme.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .medium))
                Text(keep ? "Kept on this Mac" : "Available online · \(Fmt.bytes(item.onMac ?? 0)) on Mac")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Badge(text: keep ? "Offline" : "Online", filled: keep)
            Toggle("", isOn: Binding(get: { keep }, set: { onChange($0) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .help(keep ? "Stop keeping on this Mac" : "Keep on this Mac")
        }
        .padding(.vertical, 4)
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
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recently Deleted").font(.system(size: 15, weight: .semibold))
                    Text("Deleted files stay here for 30 days, then Google removes them for good.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            if items.isEmpty && !loading {
                Text(model.status.connected ? "Nothing deleted in the last 30 days." : "Connect the drive to see deleted files.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items) { item in
                    HStack(spacing: 12) {
                        Image(systemName: fileIcon(item.name, isDir: item.isDir))
                            .font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.system(size: 13, weight: .medium))
                            Text("Deleted \(Fmt.relative(item.deletedAt)) · gone for good \(Fmt.relative(item.expiresAt))")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") { Task { await restore(item) } }
                        Menu {
                            Button("Delete Now…", role: .destructive) { confirmForever = item }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
            ErrorLine(text: error).padding(10)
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
        do { try await model.restoreDeleted(item.id); items.removeAll { $0.id == item.id } } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func forever(_ item: DeletedItem) async {
        do { try await model.deleteForever(item.id); items.removeAll { $0.id == item.id } } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}
