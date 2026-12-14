import AppKit
import SwiftUI

// MARK: - macOS Liquid Glass Primitives

/// Wraps sibling glass controls in a native `GlassEffectContainer` on macOS 26+
/// so adjacent pills/buttons refract and morph together seamlessly.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    /// Applies native macOS 26 Liquid Glass with a crisp translucent fallback on macOS 13–15.
    @ViewBuilder
    func liquidGlassSurface(
        cornerRadius: CGFloat = 16,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tint { g = g.tint(tint) }
                if interactive { g = g.interactive() }
                return g
            }()
            self.glassEffect(base, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint?.opacity(0.14) ?? Color.primary.opacity(0.03))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
        }
    }

    /// Applies native macOS 26 Liquid Glass in a Capsule shape.
    @ViewBuilder
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tint { g = g.tint(tint) }
                if interactive { g = g.interactive() }
                return g
            }()
            self.glassEffect(base, in: Capsule())
        } else {
            self
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(tint?.opacity(0.18) ?? Color.primary.opacity(0.04)))
                )
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        }
    }

    /// Crisp `#F3F5F7` light aesthetic card sitting on `#1F1F1F` canvas.
    func lightBentoCard(cornerRadius: CGFloat = 18) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.lightCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }

    /// A grouped-settings card: white on the light window, a slightly
    /// lighter grey than the window on the dark one, with a hairline edge.
    func darkBentoCard(cornerRadius: CGFloat = 16) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: NSColor(name: nil) { a in
                        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                            ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 1, alpha: 1)
                    }))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
    }
}

// MARK: - Glass Pill Buttons

struct GlassPillButton: View {
    var title: String
    var icon: String? = nil
    var prominent: Bool = false
    var lightSurface: Bool = false
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .foregroundStyle(foregroundColor)
            .background(backgroundFill)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(hovering && isEnabled ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    @Environment(\.isEnabled) private var isEnabled

    private var foregroundColor: Color {
        if prominent { return Palette.onInk }
        return lightSurface ? Theme.inkDark : Color.primary
    }

    @ViewBuilder
    private var backgroundFill: some View {
        if prominent {
            Capsule().fill(hovering ? Palette.ink.opacity(0.9) : Palette.ink)
        } else if lightSurface {
            Capsule().fill(hovering ? Theme.lightCardSubtle : Color.black.opacity(0.06))
        } else {
            Capsule().fill(Color.primary.opacity(hovering ? 0.12 : 0.07))
        }
    }

    private var borderColor: Color {
        if prominent { return Color.primary.opacity(0.08) }
        return lightSurface ? Color.black.opacity(0.08) : Color.primary.opacity(0.10)
    }
}

// MARK: - OpenMount "0 B on Mac" Pill

struct OnMacPill: View {
    var bytes: Int64
    var lightSurface: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(bytes == 0 ? Theme.green : Color.secondary)
                .frame(width: 6, height: 6)
            Text("\(Fmt.bytes(bytes)) on Mac")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(textColor)
        .background(
            Capsule().fill(pillBackground)
        )
        .overlay(
            Capsule().strokeBorder(pillBorder, lineWidth: 1)
        )
    }

    private var textColor: Color {
        if bytes == 0 {
            return lightSurface ? Theme.greenInk : Theme.green
        }
        return lightSurface ? Theme.inkDark : Color.primary
    }

    private var pillBackground: Color {
        if bytes == 0 {
            return lightSurface ? Theme.green.opacity(0.14) : Theme.green.opacity(0.16)
        }
        return lightSurface ? Color.black.opacity(0.06) : Color.primary.opacity(0.08)
    }

    private var pillBorder: Color {
        if bytes == 0 {
            return Theme.green.opacity(0.26)
        }
        return lightSurface ? Color.black.opacity(0.08) : Color.primary.opacity(0.10)
    }
}

// MARK: - Folder card

/// A folder drawn as a folder: a grey back with its tab, two sheets of
/// paper peeking out, and a frosted front that fades downward and carries
/// the name and a monospaced count line ("16 FILES").
struct TactileFolderCard: View {
    var name: String
    var subtitle: String
    var isOffline: Bool = false
    var isSelected: Bool = false
    var compact: Bool = false
    var onOpen: () -> Void = {}

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var back: Color { Palette.folderBack(for: name) }

    /// Dark text on the two light backs, light text on the darker ones.
    private var text: Color {
        let i = Palette.folderBacks.firstIndex(of: back) ?? 0
        return i < 2 ? Palette.dark : Palette.light
    }

    var body: some View {
        let height: CGFloat = compact ? 128 : 150
        let tabH = height * 0.12
        ZStack(alignment: .bottom) {
            FolderTabShape(tabHeightRatio: 0.12, cornerRatio: 0.12)
                .fill(back)

            // Paper sheets tucked inside.
            ZStack {
                paper.rotationEffect(.degrees(-1.5)).offset(x: -6, y: hovering && !reduceMotion ? -5 : 0)
                paper.rotationEffect(.degrees(1.2)).offset(x: 6, y: hovering && !reduceMotion ? -8 : -2)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, tabH + 6)
            .padding(.horizontal, 14)

            front
                .frame(height: height * 0.7)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name)
                            .font(.system(size: compact ? 15 : 17, weight: .bold))
                            .tracking(-0.3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        countLine
                            .opacity(0.75)
                            .contentTransition(.opacity)
                    }
                    .foregroundStyle(text)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
                .overlay(alignment: .topTrailing) {
                    if isOffline {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(text.opacity(0.7))
                            .padding(10)
                            .help("Kept on this Mac")
                    }
                }
        }
        .frame(height: height)
        .overlay(
            FolderTabShape(tabHeightRatio: 0.12, cornerRatio: 0.12)
                .stroke(isSelected ? Palette.ink.opacity(0.9) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 2.5 : 0.75)
        )
        .shadow(color: .black.opacity(hovering ? 0.22 : 0.1), radius: hovering ? 12 : 6, y: hovering ? 6 : 3)
        .scaleEffect(hovering && !reduceMotion ? 1.02 : 1)
        .animation(Motion.hover(reduceMotion), value: hovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .contentShape(FolderTabShape(tabHeightRatio: 0.12, cornerRatio: 0.12))
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { onOpen() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), folder, \(subtitle)")
    }

    /// "14 FILES · 2 FOLDERS" at the wide tracking when it fits, else
    /// tighter and a point smaller, and only then scaled down a little:
    /// never cut off with an ellipsis at the narrowest grid width.
    private var countLine: some View {
        let t = subtitle.uppercased()
        return ViewThatFits(in: .horizontal) {
            Text(t)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .tracking(1)
                .lineLimit(1)
                .fixedSize()
            Text(t)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(0.2)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var paper: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Palette.light)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.06), lineWidth: 0.75)
            )
            .frame(height: 40)
    }

    /// Frosted front: blurs what's behind it, light at the top and fading
    /// into the folder's own grey at the bottom.
    @ViewBuilder
    private var front: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let wash = LinearGradient(colors: [Color.white.opacity(0.55), back.opacity(0.55), back.opacity(0.9)],
                                  startPoint: .top, endPoint: .bottom)
        let rim = shape.strokeBorder(
            LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
            lineWidth: 1)
        if #available(macOS 26.0, *) {
            shape.fill(wash)
                .glassEffect(.regular.tint(back.opacity(0.3)), in: shape)
                .overlay(rim)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(wash))
                .overlay(rim)
        }
    }
}

extension View {
    /// The light card behind folder and file cards: the system's content
    /// background, a hairline edge and a very soft shadow. Adapts to dark
    /// mode; selection is an accent ring.
    func softCard(selected: Bool, hovering: Bool, cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(shape.fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(shape.fill(selected ? Palette.selection : Color.clear).allowsHitTesting(false))
            .overlay(shape.strokeBorder(selected ? Palette.ink.opacity(0.85) : Color.primary.opacity(0.07),
                                        lineWidth: selected ? 2.5 : 1))
            .shadow(color: .black.opacity(hovering ? 0.12 : 0.05), radius: hovering ? 14 : 8, y: hovering ? 6 : 2)
    }
}

// MARK: - File card

/// A file as a soft card matching the folder cards: a tinted type icon,
/// the name, and a monospaced type and size line.
struct FileBentoCard: View {
    var item: FileItem
    var isSelected: Bool
    var onOpen: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var extLabel: String {
        let ext = (item.name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "FILE" : ext
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Image(systemName: fileIcon(item.name, isDir: false))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 46, height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(iconColor.opacity(0.14))
                    )
                Spacer(minLength: 4)
                if item.offline ?? false {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .help("Kept on this Mac")
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.headline)
                    .tracking(-0.2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(extLabel) · \(Fmt.bytes(item.size))")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .softCard(selected: isSelected, hovering: hovering)
        .scaleEffect(hovering && !reduceMotion ? 1.02 : 1)
        .animation(Motion.hover(reduceMotion), value: hovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { onOpen() }
        .help(item.modified.map { "Modified \(Fmt.relative($0))" } ?? item.name)
    }

    /// File-type icons stay neutral.
    private var iconColor: Color { .secondary }
}

// MARK: - File Picker Helper

@MainActor
func pickFilesToUpload(model: AppModel, into folder: String = "") {
    NSApp.activate(ignoringOtherApps: true)
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.prompt = "Add"
    panel.message = "Choose files or folders to add to Lockling. They're encrypted on this Mac first."
    if panel.runModal() == .OK, !panel.urls.isEmpty {
        model.handleDrop(panel.urls, into: folder)
    }
}
