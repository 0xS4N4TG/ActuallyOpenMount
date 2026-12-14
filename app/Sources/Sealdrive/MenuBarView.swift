import SwiftUI
import UniformTypeIdentifiers

/// The popover under the menu bar icon.
///
/// On macOS 26 the popover itself is Liquid Glass, so this view paints no
/// background of its own: content sits directly on the system glass, uses
/// semantic colours (works in light and dark), and its controls are native
/// glass buttons grouped in one GlassEffectContainer. The whole popover is
/// a drop target; it lights up only while something is dragged over it.
struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    var openWindow: (WindowTab?) -> Void
    var openSearch: () -> Void
    var quit: () -> Void

    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 14)

            if model.phase == .ready {
                if model.status.isUploading {
                    Divider().padding(.horizontal, 16)
                    UploadSection()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
                if !model.dropFiles.isEmpty {
                    Divider().padding(.horizontal, 16)
                    DropResults()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
                if let err = model.status.lastError ?? model.message, !err.isEmpty {
                    Divider().padding(.horizontal, 16)
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }

            footer
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .padding(.top, 4)
        }
        .frame(width: 320)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        Label("Drop to add to Sealdrive", systemImage: "lock.fill")
                            .font(.headline)
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(6)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            guard model.phase == .ready, model.status.connected else { return false }
            model.handleDrop(providers: providers)
            return true
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AppLogo(size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("Sealdrive")
                    .font(.headline)
                HStack(spacing: 6) {
                    Circle()
                        .fill(stateColor)
                        .frame(width: 7, height: 7)
                    Text(statusLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            primaryAction
        }
    }

    @ViewBuilder
    private var primaryAction: some View {
        if model.phase != .ready {
            Button("Open") { openWindow(nil) }
                .glassButton(prominent: true)
        } else if model.status.connected {
            Button {
                model.openDrive()
            } label: {
                Label("Finder", systemImage: "folder")
            }
            .glassButton(prominent: true)
            .help("Show Sealdrive in Finder")
        } else {
            Button("Unlock") { openWindow(nil) }
                .glassButton(prominent: true)
                .disabled(model.working)
        }
    }

    /// One line that says what's happening, never two numbers for the same
    /// thing.
    private var statusLine: String {
        switch model.phase {
        case .starting, .checking: return "Starting…"
        case .signingIn: return "Finish signing in in your browser"
        case .failed: return "Needs attention"
        case .unlock, .recover: return "Locked"
        case .turnOnFinder: return "Turn on in System Settings"
        case .ready: break
        default: return "Not set up"
        }
        let s = model.status
        if !s.connected { return "Locked" }
        if s.paused { return "Uploads paused" }
        if s.isUploading { return model.uploadHeadline }
        let onMac = model.finder.onMacBytes
        return onMac > 0 ? "Up to date · \(Fmt.bytes(onMac)) on this Mac" : "Up to date · nothing stored on this Mac"
    }

    private var stateColor: Color {
        guard model.phase == .ready, model.status.connected else { return .secondary }
        if model.status.paused { return .orange }
        if model.status.isUploading { return .accentColor }
        return .green
    }

    // MARK: Footer

    private var footer: some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: openSearch) {
                    Label("Search", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .glassButton()
                .help("Search your drive (⌃⌥O)")
                .disabled(model.phase != .ready)

                iconButton("macwindow", "Open the Sealdrive window") { openWindow(.drive) }
                iconButton("gearshape", "Settings") { openWindow(.settings) }
                iconButton("power", "Quit Sealdrive", quit)
            }
        }
    }

    private func iconButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 18, height: 18)
        }
        .glassButton(circle: true)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Upload progress: what is uploading, how far, and a pause control.
struct UploadSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.status
        let total = max(s.uploadBytes, 1)
        let frac = min(1, Double(s.uploadDone) / Double(total))
        // With many small files the byte total is tiny and jumps around;
        // show the file count then, and bytes only for real transfers.
        let showBytes = s.uploadBytes >= 1 << 20
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ProgressView(value: frac)
                    .progressViewStyle(.linear)
                    .tint(s.paused ? .orange : .accentColor)
                    .animation(.easeOut(duration: 0.25), value: frac)
                Button {
                    model.togglePause()
                } label: {
                    Image(systemName: s.paused ? "play.fill" : "pause.fill")
                        .frame(width: 14, height: 14)
                }
                .glassButton(circle: true)
                .help(s.paused ? "Resume uploads" : "Pause uploads")
            }
            if showBytes {
                Text("\(Fmt.bytes(s.uploadDone)) of \(Fmt.bytes(s.uploadBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ForEach(Array(s.uploadList.prefix(3).enumerated()), id: \.offset) { _, u in
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.circle")
                        .foregroundStyle(.secondary)
                    Text((u.name as NSString).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if u.size > 0 {
                        Text("\(Int(Double(u.done) / Double(max(u.size, 1)) * 100))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .font(.callout)
            }
        }
    }
}

/// Files just dropped on the popover or the menu bar icon.
struct DropResults: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.dropFiles) { f in
                HStack(spacing: 6) {
                    Image(systemName: "doc")
                        .foregroundStyle(.secondary)
                    Text(f.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if let why = f.failed {
                        Text("Failed")
                            .foregroundStyle(.red)
                            .help(why)
                    } else if f.saved {
                        Text("Added")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .font(.callout)
            }
        }
    }
}

// MARK: - Native glass buttons

extension View {
    /// macOS 26 Liquid Glass buttons (`.glass` / `.glassProminent`), with the
    /// standard bordered styles on earlier systems.
    @ViewBuilder
    func glassButton(prominent: Bool = false, circle: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
                    .buttonBorderShape(circle ? .circle : .capsule)
                    .controlSize(.large)
            } else {
                self.buttonStyle(.glass)
                    .buttonBorderShape(circle ? .circle : .capsule)
                    .controlSize(.large)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                self.buttonStyle(.bordered).controlSize(.large)
            }
        }
    }
}
