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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canDrop: Bool { model.phase == .ready && model.status.connected }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if canDrop {
                FolderDropCard()
                    .padding(.horizontal, 14)
                    .padding(.top, 14)
                    .transition(.opacity)
            }

            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            if model.phase == .ready {
                if model.status.isUploading {
                    UploadSection(height: 52)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                        .transition(Motion.slide(.top, reduceMotion))
                }
                if !model.dropFiles.isEmpty {
                    Divider().padding(.horizontal, 16)
                    DropResults()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .transition(.opacity)
                }
                if model.status.connected && model.capabilities.shareLinks {
                    RecentLinksSection()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .task {
                            // Fresh when the popover opens, and while a link is still being prepared.
                            while !Task.isCancelled {
                                await ShareLinks.shared.refresh(model: model)
                                let busy = ShareLinks.shared.recent.contains { $0.isPreparing }
                                try? await Task.sleep(nanoseconds: busy ? 2_000_000_000 : 15_000_000_000)
                            }
                        }
                }
                if let err = model.status.lastError ?? model.message, !err.isEmpty {
                    Divider().padding(.horizontal, 16)
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .transition(.opacity)
                }
            }

            footer
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .padding(.top, 4)
        }
        .frame(width: 340)
        .tint(Palette.accent)
        .animation(Motion.spring(reduceMotion), value: model.status.isUploading)
        .animation(Motion.spring(reduceMotion), value: model.dropFiles.count)
        .animation(Motion.spring(reduceMotion), value: canDrop)
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        .overlay {
            // Drops anywhere in the popover work too; the card shows its own highlight.
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.ink.opacity(0.6), lineWidth: 2)
                    .padding(4)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            guard canDrop else { return false }
            model.handleDrop(providers: providers)
            return true
        }
        // The popover follows the content's ideal height (preferredContentSize)
        // and animates to it. While it does, the hosting view is briefly
        // taller or shorter than the content; pinned to the top, the content
        // stays still under the menu bar instead of being re-centred (or
        // squeezed) on every frame, so sections slide in and out smoothly.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AppLogo(size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("Lockling")
                    .font(.headline)
                Text(statusLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: statusLine)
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
            .help("Show Lockling in Finder")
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
        return onMac > 0 ? "\(Fmt.bytes(onMac)) on this Mac" : "Nothing stored on this Mac"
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

                iconButton("macwindow", "Open the Lockling window") { openWindow(.drive) }
                iconButton("gearshape", "Settings") { openWindow(.settings) }
                iconButton("power", "Quit Lockling", quit)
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
    /// The app's two button looks: a solid ink pill for the one primary
    /// action, and an outlined pill for everything else. (Liquid Glass is
    /// left to the system's own toolbar and sidebar.)
    @ViewBuilder
    func glassButton(prominent: Bool = false, circle: Bool = false) -> some View {
        if prominent {
            self.buttonStyle(InkButtonStyle(circle: circle))
        } else {
            self.buttonStyle(OutlinePillStyle(circle: circle))
        }
    }
}

/// The primary button: a solid ink capsule (or circle) with `onInk` text.
struct InkButtonStyle: ButtonStyle {
    var circle = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        InkLabel(configuration: configuration, circle: circle, isEnabled: isEnabled)
    }

    private struct InkLabel: View {
        let configuration: Configuration
        let circle: Bool
        let isEnabled: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.onInk)
                .padding(.horizontal, circle ? 0 : 16)
                .frame(minWidth: circle ? 30 : nil, minHeight: circle ? 30 : 32)
                .background {
                    if circle { Circle().fill(Palette.ink) } else { Capsule().fill(Palette.ink) }
                }
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : (hovering ? 0.92 : 1)) : 0.4)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: hovering)
        }
    }
}
