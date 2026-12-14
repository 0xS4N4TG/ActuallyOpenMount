import SwiftUI
import UniformTypeIdentifiers

/// The popover under the menu bar icon — OpenMount flow with #1F1F1F + #F3F5F7 + Liquid Glass.
struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    var openWindow: (WindowTab?) -> Void
    var openSearch: () -> Void
    var quit: () -> Void

    private var quickFolders: [FileItem] {
        Array(model.rootItems.filter(\.isDir).prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top search pill bar (Images 7 & 8 inspired floating popover top bar)
            topCommandBar

            if model.phase == .ready {
                // Vertical timeline status + big tactile folder attachment (Images 7 & 8)
                timelineDriveCard

                if !quickFolders.isEmpty && model.status.connected {
                    folderQuickRow
                }
                if model.status.isUploading { UploadPanel() }
                DropZone()
                ErrorLine(text: model.status.lastError ?? model.message)
            } else {
                setupRow
            }
            footer
        }
        .padding(14)
        .frame(width: 356)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }

    private var topCommandBar: some View {
        HStack(spacing: 10) {
            Button(action: openSearch) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text("Search Sealdrive…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.50))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .liquidGlassCapsule(interactive: true)
            }
            .buttonStyle(.plain)

            Button(action: openSearch) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.inkDark)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.lightCard))
            }
            .buttonStyle(.plain)
            .help("Quick Search (⌃⌥O)")
        }
    }

    private var timelineDriveCard: some View {
        HStack(alignment: .top, spacing: 12) {
            // Vertical status timeline rail (Images 7 & 8)
            VStack(spacing: 0) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 9, height: 9)
                    .shadow(color: stateColor.opacity(0.7), radius: 5)
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1.5, height: 54)
                Circle()
                    .fill(Theme.warn)
                    .frame(width: 6, height: 6)
            }
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(stateText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                    Spacer()
                    OnMacPill(bytes: model.finder.onMacBytes, lightSurface: false)
                }

                Text(model.status.connected
                     ? "Your encrypted drive is ready; open in Finder anytime."
                     : "Connect Sealdrive to mount your encrypted files.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)

                // Big tactile folder attachment (Images 7 & 8)
                Button {
                    if model.status.connected { model.openDrive() } else { Task { await model.connect() } }
                } label: {
                    HStack(spacing: 12) {
                        ZStack(alignment: .bottom) {
                            FolderBackShape()
                                .fill(Theme.folderPalette[0].top)
                                .frame(width: 48, height: 38)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Theme.lightCard)
                                .frame(width: 36, height: 14)
                                .offset(y: -16)
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Theme.folderPalette[0].front)
                                .frame(width: 48, height: 26)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sealdrive")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(.white)
                            Text(model.status.connected ? model.driveSummary : "Not connected")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.white.opacity(0.55))
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .darkBentoCard(cornerRadius: 16)
    }

    private var header: some View {
        HStack(spacing: 9) {
            AppLogo(size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Sealdrive")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                HStack(spacing: 4) {
                    Circle().fill(stateColor).frame(width: 6, height: 6)
                    Text(stateText)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }
            Spacer()
            if model.phase == .ready {
                OnMacPill(bytes: model.finder.onMacBytes, lightSurface: false)
            }
        }
    }

    private var stateText: String {
        guard model.phase == .ready else { return "Setup required" }
        let s = model.status
        if !s.connected { return "Not connected" }
        if s.paused { return "Paused" }
        if s.isUploading { return "Uploading" }
        return "Unlocked · Keychain"
    }

    private var stateColor: Color {
        guard model.phase == .ready, model.status.connected else { return Color.white.opacity(0.35) }
        if model.status.paused { return Theme.warn }
        if model.status.isUploading { return Theme.accent }
        return Theme.green
    }

    // OpenMount quick folder pills + Stream pill
    private var folderQuickRow: some View {
        HStack(spacing: 6) {
            ForEach(Array(quickFolders.enumerated()), id: \.element.id) { idx, folder in
                Button {
                    model.navigateToFolder(folder.path)
                    openWindow(.files)
                } label: {
                    Text(folder.name)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(idx == 0 ? .white : Color.white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(idx == 0 ? Theme.accent : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Text("Stream")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Theme.soft))
        }
    }

    private var driveRow: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Theme.accent.opacity(0.14))
                    .frame(width: 40, height: 40)
                Image(systemName: "externaldrive.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Sealdrive")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.inkDark)
                Text(model.status.connected ? model.driveSummary : "Not in Finder right now")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.inkMuted)
            }
            Spacer()
            if model.status.connected {
                GlassPillButton(title: "Finder", icon: "arrow.up.right", prominent: true, lightSurface: true) {
                    model.openDrive()
                }
            } else {
                GlassPillButton(title: "Connect", prominent: true, lightSurface: true) {
                    Task { await model.connect() }
                }
                .disabled(model.working)
            }
        }
        .padding(12)
        .lightBentoCard(cornerRadius: 15)
    }

    private var setupRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(setupText)
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
            GlassPillButton(title: "Open Sealdrive", icon: "macwindow", prominent: true) {
                openWindow(nil)
            }
        }
        .padding(12)
        .darkBentoCard(cornerRadius: 14)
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
        GlassGroup(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if model.status.connected { model.openDrive() } else { Task { await model.connect() } }
                } label: {
                    HStack(spacing: 6) {
                        Text(model.status.connected ? "Open Finder" : "Connect")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.14)))
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .liquidGlassCapsule(interactive: true)
                }
                .buttonStyle(.plain)

                Spacer()

                footerIcon("macwindow", "Open Sealdrive window") { openWindow(.drive) }
                footerIcon("gearshape", "Settings") { openWindow(.settings) }
                footerIcon("power", "Quit Sealdrive", quit)
            }
        }
        .padding(.top, 2)
    }

    private func footerIcon(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))
                .frame(width: 28, height: 28)
                .liquidGlassCapsule(interactive: true)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// OpenMount-style upload progress card: "Uploading 2 files · 7s left" with pause, bar and byte count.
struct UploadPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.status
        let total = max(s.uploadBytes, 1)
        let frac = min(1, Double(s.uploadDone) / Double(total))
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center) {
                Text(model.uploadHeadline)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button { model.togglePause() } label: {
                    Image(systemName: s.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(s.paused ? "Resume uploads" : "Pause uploads")
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(s.paused ? Theme.warn : Theme.accent)
                        .frame(width: max(6, geo.size.width * frac))
                        .animation(.easeOut(duration: 0.25), value: frac)
                }
            }
            .frame(height: 6)

            HStack {
                Text("\(Fmt.bytes(s.uploadDone)) of \(Fmt.bytes(s.uploadBytes))")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text("\(Int(frac * 100))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.78))
            }

            if !s.uploadList.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(s.uploadList.prefix(3).enumerated()), id: \.offset) { _, u in
                        HStack(spacing: 7) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.accent)
                            Text((u.name as NSString).lastPathComponent)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.white.opacity(0.85))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(u.size > 0 ? "\(Int(Double(u.done) / Double(max(u.size, 1)) * 100))%" : "")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.55))
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(13)
        .darkBentoCard(cornerRadius: 14)
    }
}

/// Drop files here (or on the menu bar icon) to lock them on your Mac before upload.
struct DropZone: View {
    @EnvironmentObject var model: AppModel
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.dropFiles.isEmpty {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Theme.soft)
                            .frame(width: 34, height: 34)
                        Image(systemName: "lock.doc.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Drop files to lock on your Mac")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Encrypted with AES-256 before upload")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.50))
                    }
                    Spacer(minLength: 0)
                }
            } else {
                let locking = model.dropFiles.contains { !$0.saved && $0.failed == nil }
                HStack(spacing: 8) {
                    Image(systemName: locking ? "lock.rotation" : "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(locking ? Theme.accent : Theme.green)
                    Text(locking ? "Locking on your Mac…" : "Saved to Sealdrive")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                ForEach(model.dropFiles) { f in
                    HStack(spacing: 7) {
                        Image(systemName: "lock")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .frame(width: 14)
                        Text(f.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.9))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if f.failed != nil {
                            Text("Failed")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Theme.danger)
                                .help(f.failed ?? "")
                        } else if f.saved {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text("Saved")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(Theme.green)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(targeted ? Theme.accent.opacity(0.14) : Color.white.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .foregroundStyle(targeted ? Theme.accent : Theme.accent.opacity(0.40))
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            model.handleDrop(providers: providers)
            return true
        }
    }
}
