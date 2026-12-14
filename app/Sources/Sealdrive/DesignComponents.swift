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
                                .fill(tint?.opacity(0.14) ?? Color.white.opacity(0.04))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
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
                        .overlay(Capsule().fill(tint?.opacity(0.18) ?? Color.white.opacity(0.06)))
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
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

    /// Elevated dark graphite bento card on `#1F1F1F` canvas.
    func darkBentoCard(cornerRadius: CGFloat = 16) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.surface)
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
            .scaleEffect(hovering ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var foregroundColor: Color {
        if prominent { return .white }
        return lightSurface ? Theme.inkDark : Color.white.opacity(0.9)
    }

    @ViewBuilder
    private var backgroundFill: some View {
        if prominent {
            Capsule().fill(hovering ? Theme.accent.opacity(0.9) : Theme.accent)
        } else if lightSurface {
            Capsule().fill(hovering ? Theme.lightCardSubtle : Color.black.opacity(0.06))
        } else {
            Capsule().fill(hovering ? Color.white.opacity(0.14) : Color.white.opacity(0.08))
        }
    }

    private var borderColor: Color {
        if prominent { return Color.white.opacity(0.18) }
        return lightSurface ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
    }
}

// MARK: - OpenMount "0 B on Mac" Pill

struct OnMacPill: View {
    var bytes: Int64
    var lightSurface: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(bytes == 0 ? Theme.green : Theme.accent)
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
        return lightSurface ? Theme.inkDark : Color.white.opacity(0.88)
    }

    private var pillBackground: Color {
        if bytes == 0 {
            return lightSurface ? Theme.green.opacity(0.14) : Theme.green.opacity(0.16)
        }
        return lightSurface ? Color.black.opacity(0.06) : Color.white.opacity(0.09)
    }

    private var pillBorder: Color {
        if bytes == 0 {
            return Theme.green.opacity(0.26)
        }
        return lightSurface ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
    }
}

// MARK: - Tactile Folder Card (inspired by Apple/OpenMount folder silhouette + paper peeks)

struct FolderBackShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 14
        let tabW: CGFloat = min(rect.width * 0.42, 74)
        let tabH: CGFloat = 14
        var p = Path()
        p.move(to: CGPoint(x: 0, y: r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: tabW - 8, y: 0))
        p.addCurve(
            to: CGPoint(x: tabW + 10, y: tabH),
            control1: CGPoint(x: tabW + 2, y: 0),
            control2: CGPoint(x: tabW, y: tabH)
        )
        p.addLine(to: CGPoint(x: rect.width - r, y: tabH))
        p.addQuadCurve(to: CGPoint(x: rect.width, y: tabH + r), control: CGPoint(x: rect.width, y: tabH))
        p.addLine(to: CGPoint(x: rect.width, y: rect.height - r))
        p.addQuadCurve(to: CGPoint(x: rect.width - r, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
        p.addLine(to: CGPoint(x: r, y: rect.height))
        p.addQuadCurve(to: CGPoint(x: 0, y: rect.height - r), control: CGPoint(x: 0, y: rect.height))
        p.closeSubpath()
        return p
    }
}

struct TactileFolderCard: View {
    var name: String
    var subtitle: String
    var isOffline: Bool = false
    var isSelected: Bool = false
    var compact: Bool = false
    var onOpen: () -> Void = {}

    @State private var hovering = false

    private var palette: (top: Color, front: Color) {
        Theme.folderColors(for: name)
    }

    var body: some View {
        let cardHeight: CGFloat = compact ? 92 : 112
        ZStack(alignment: .bottom) {
            // Back folder tab silhouette
            FolderBackShape()
                .fill(
                    LinearGradient(
                        colors: [palette.top, palette.top.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Crisp paper peeks tucked inside the folder pocket
            HStack(spacing: -14) {
                paperSheet(rotation: -4, offsetY: hovering ? -4 : 0)
                paperSheet(rotation: 2.5, offsetY: hovering ? -6 : -1)
            }
            .padding(.bottom, cardHeight * 0.44)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: hovering)

            // Front pocket
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(name)
                        .font(.system(size: compact ? 13 : 14.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isOffline {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.92))
                            .help("Kept offline on this Mac")
                    } else {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, compact ? 10 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [palette.front, palette.front.opacity(0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
            )
        }
        .frame(height: cardHeight)
        .overlay(
            FolderBackShape()
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
        )
        .shadow(color: .black.opacity(hovering ? 0.36 : 0.20), radius: hovering ? 14 : 8, y: hovering ? 6 : 3)
        .scaleEffect(hovering ? 1.018 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.78), value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { onOpen() }
    }

    private func paperSheet(rotation: Double, offsetY: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Theme.lightCard)
            .frame(width: compact ? 46 : 56, height: compact ? 28 : 34)
            .overlay(
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(Color.black.opacity(0.14)).frame(width: 24, height: 2.5)
                    Capsule().fill(Color.black.opacity(0.09)).frame(width: 34, height: 2.5)
                }
                .padding(.top, 7)
                .padding(.leading, 7),
                alignment: .topLeading
            )
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            .rotationEffect(.degrees(rotation))
            .offset(y: offsetY)
    }
}

// MARK: - Crisp File Bento Card (Image 6 inspired #F3F5F7 editorial card)

struct FileBentoCard: View {
    var item: FileItem
    var isSelected: Bool
    var onOpen: () -> Void

    @State private var hovering = false

    private var extLabel: String {
        let ext = (item.name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "FILE" : ext
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(item.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.inkDark)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(iconColor.opacity(0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: fileIcon(item.name, isDir: false))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }

            // Editorial metadata lines (Image 6 card feel)
            VStack(alignment: .leading, spacing: 3) {
                Text("Type: \(extLabel) · \(Fmt.bytes(item.size))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.inkMuted)
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.greenInk)
                    Text((item.offline ?? false) ? "Kept offline on this Mac" : "AES-256 encrypted · Streams on demand")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.inkMuted.opacity(0.85))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            HStack(alignment: .center) {
                Text(dateStamp)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(Theme.inkMuted)
                Spacer()
                if item.offline ?? false {
                    Badge(text: "Offline", filled: true, tone: .green, icon: "checkmark")
                } else {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.inkMuted.opacity(0.75))
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isSelected ? Theme.lightCard : Theme.lightCard.opacity(hovering ? 1.0 : 0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent : Color.black.opacity(0.06), lineWidth: isSelected ? 2 : 1)
        )
        .shadow(color: .black.opacity(hovering ? 0.30 : 0.18), radius: hovering ? 14 : 8, y: hovering ? 6 : 3)
        .scaleEffect(hovering ? 1.016 : 1.0)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { onOpen() }
    }

    private var dateStamp: String {
        guard let d = item.modified else { return "ENCRYPTED" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year(.twoDigits)).uppercased()
    }

    private var iconColor: Color {
        switch (item.name as NSString).pathExtension.lowercased() {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm": return Color(red: 0.45, green: 0.36, blue: 0.95)
        case "jpg", "jpeg", "png", "heic", "gif", "webp": return Color(red: 0.90, green: 0.36, blue: 0.48)
        case "pdf": return Color(red: 0.88, green: 0.25, blue: 0.25)
        case "zip", "gz", "tar", "7z", "dmg", "rar": return Color(red: 0.85, green: 0.52, blue: 0.12)
        case "mp3", "m4a", "wav", "flac": return Color(red: 0.10, green: 0.68, blue: 0.55)
        default: return Theme.accent
        }
    }
}

// MARK: - File Picker Helper

@MainActor
func pickFilesToUpload(model: AppModel) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.prompt = "Lock & Upload"
    panel.message = "Choose files or folders to encrypt on this Mac and upload to Sealdrive."
    if panel.runModal() == .OK, !panel.urls.isEmpty {
        model.handleDrop(panel.urls)
    }
}
