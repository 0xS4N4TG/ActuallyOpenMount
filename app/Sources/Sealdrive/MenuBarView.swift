import SwiftUI
import UniformTypeIdentifiers

/// The popover under the menu bar icon.
struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    var openWindow: (WindowTab?) -> Void
    var openSearch: () -> Void
    var quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.phase == .ready {
                driveRow
                if model.status.isUploading { UploadPanel() }
                DropZone()
                ErrorLine(text: model.status.lastError ?? model.message)
            } else {
                setupRow
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        .tint(Theme.accent)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppLogo(size: 26)
            Text("Sealdrive").font(.system(size: 14, weight: .semibold))
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(stateColor).frame(width: 7, height: 7)
                Text(stateText).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var stateText: String {
        guard model.phase == .ready else { return "Not set up" }
        let s = model.status
        if !s.connected { return "Not connected" }
        if s.paused { return "Paused" }
        if s.isUploading { return "Uploading" }
        return "Up to date"
    }

    private var stateColor: Color {
        guard model.phase == .ready, model.status.connected else { return .secondary }
        if model.status.paused { return Theme.warn }
        return Theme.accent
    }

    private var driveRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.fill")
                .font(.system(size: 22))
                .foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.soft))
            VStack(alignment: .leading, spacing: 2) {
                Text("Sealdrive").font(.system(size: 13, weight: .semibold))
                Text(model.status.connected ? model.driveSummary : "Not in Finder right now")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if model.status.connected {
                Button("Open") { model.openDrive() }.controlSize(.small)
            } else {
                Button("Connect") { Task { await model.connect() } }
                    .controlSize(.small).buttonStyle(.borderedProminent).disabled(model.working)
            }
        }
    }

    private var setupRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(setupText).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Sealdrive") { openWindow(nil) }.buttonStyle(.borderedProminent)
        }
    }

    private var setupText: String {
        switch model.phase {
        case .starting, .checking: return "Starting up…"
        case .signingIn: return "Finish signing in to Google in your browser."
        case .failed(let m): return m
        case .unlock, .recover: return "Unlock Sealdrive on this Mac to see your files."
        case .turnOnFinder: return "Turn on Sealdrive in System Settings to see it in Finder."
        default: return "Sign in with Google to set up your encrypted drive."
        }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            footerButton("magnifyingglass", "Search  ⌃⌥O", openSearch)
            footerButton("macwindow", "Sealdrive window") { openWindow(.files) }
            footerButton("gearshape", "Settings") { openWindow(.settings) }
            Spacer()
            footerButton("power", "Quit Sealdrive", quit)
        }
    }

    private func footerButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 26, height: 22)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// "Uploading 3 files · 15s left" with pause, bar and byte count.
struct UploadPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.status
        let total = max(s.uploadBytes, 1)
        let frac = min(1, Double(s.uploadDone) / Double(total))
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(model.uploadHeadline).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { model.togglePause() } label: {
                    Image(systemName: s.paused ? "play.circle.fill" : "pause.circle.fill").font(.system(size: 17))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.accent)
                .help(s.paused ? "Resume uploads" : "Pause uploads")
            }
            ProgressView(value: frac)
            Text("\(Fmt.bytes(s.uploadDone)) of \(Fmt.bytes(s.uploadBytes)) · \(Int(frac * 100))%")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            ForEach(Array(s.uploadList.prefix(3).enumerated()), id: \.offset) { _, u in
                HStack(spacing: 6) {
                    Image(systemName: fileIcon(u.name, isDir: false)).frame(width: 14)
                    Text((u.name as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(u.size > 0 ? "\(Int(Double(u.done) / Double(max(u.size, 1)) * 100))%" : "")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.soft))
    }
}

/// Drop files here (or on the menu bar icon) to lock them into the drive.
struct DropZone: View {
    @EnvironmentObject var model: AppModel
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.dropFiles.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "lock.doc").font(.system(size: 18)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Drop files to lock them in").font(.system(size: 12, weight: .medium))
                        Text("Encrypted on this Mac before upload").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(model.dropFiles.contains { !$0.saved && $0.failed == nil } ? "Locking on your Mac" : "Locked into Sealdrive")
                    .font(.system(size: 12, weight: .semibold))
                ForEach(model.dropFiles) { f in
                    HStack(spacing: 6) {
                        Image(systemName: fileIcon(f.name, isDir: false)).frame(width: 14)
                        Text(f.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if f.failed != nil {
                            Text("Couldn't copy").foregroundStyle(.red).help(f.failed ?? "")
                        } else if f.saved {
                            Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .font(.system(size: 11))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .foregroundStyle(targeted ? Theme.accent : Color.secondary.opacity(0.35))
        )
        .background(RoundedRectangle(cornerRadius: 10).fill(targeted ? Theme.soft : Color.clear))
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            model.handleDrop(providers: providers)
            return true
        }
    }
}
