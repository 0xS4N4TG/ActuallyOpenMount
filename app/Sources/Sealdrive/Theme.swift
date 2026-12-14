import AppKit
import SwiftUI

/// Older names for the neutral palette, kept so call sites stay put.
/// Nothing here has a hue except `danger` (system red) and the chart
/// pastels in Stats.swift.
enum Theme {
    static let canvas = Surface.window
    static let danger = Color.red
    /// Warnings are said in words, not colour: neutral grey.
    static let warn = Color.secondary
    static let border = Surface.line
}

/// The surfaces of the app, taken from the mockups on the site: a light
/// neutral window, white cards with a hairline edge and a soft shadow,
/// and in dark mode plain neutral greys (no tint, no blue cast).
enum Surface {
    /// Window background: #F3F5F7 / #1C1C1E.
    static let window = Color.dynamic(light: NSColor(srgbRed: 0.953, green: 0.961, blue: 0.969, alpha: 1),
                                      dark: NSColor(srgbRed: 0.110, green: 0.110, blue: 0.118, alpha: 1))
    static let nsWindow = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.110, green: 0.110, blue: 0.118, alpha: 1)
            : NSColor(srgbRed: 0.953, green: 0.961, blue: 0.969, alpha: 1)
    }
    static let nsCardBG = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.137, green: 0.137, blue: 0.145, alpha: 1) : NSColor(white: 1, alpha: 1)
    }
    /// Cards: white / #232325.
    static let card = Color.dynamic(light: NSColor(white: 1, alpha: 1),
                                    dark: NSColor(srgbRed: 0.137, green: 0.137, blue: 0.145, alpha: 1))
    /// Fields and pills sitting on a card: white / #2C2C2E.
    static let raised = Color.dynamic(light: NSColor(white: 1, alpha: 1),
                                      dark: NSColor(srgbRed: 0.173, green: 0.173, blue: 0.180, alpha: 1))
    /// Hairlines: black 9% / white 11%.
    static let line = Color.dynamic(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.11))
    /// The empty part of a progress bar: black 8% / white 12%.
    static let track = Color.dynamic(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.12))
    /// A faint wash for dashed drop areas and search fields.
    static let wash = Color.dynamic(light: NSColor(white: 0, alpha: 0.025), dark: NSColor(white: 1, alpha: 0.04))
    /// Hover on a row or button.
    static let hover = Color.dynamic(light: NSColor(white: 0, alpha: 0.04), dark: NSColor(white: 1, alpha: 0.06))
    /// Selection, drawn by us in every list: black 7% / white 10%.
    static let selection = Color.dynamic(light: NSColor(white: 0, alpha: 0.07), dark: NSColor(white: 1, alpha: 0.10))
    static let nsSelection = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.07)
    }
    static let nsLine = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.11) : NSColor(white: 0, alpha: 0.09)
    }
    /// Plain folder glyph grey.
    static let folder = Color.dynamic(light: NSColor(srgbRed: 0.69, green: 0.71, blue: 0.74, alpha: 1),
                                      dark: NSColor(srgbRed: 0.45, green: 0.45, blue: 0.47, alpha: 1))
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }

    /// A colour that follows the light or dark appearance.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

/// Greys only: #232323 ink on white in light mode, a near-white ink on
/// #1C1C1E in dark. Red is only for destructive actions.
enum Palette {
    static let dark = Color(hex: 0x232323)
    static let light = Color(hex: 0xF3F5F7)
    /// Primary fills, checkboxes, the tint.
    static let ink = Color.adaptive(light: 0x1F1F1F, dark: 0xF3F5F7)
    /// Text and icons on an `ink` fill.
    static let onInk = Color.adaptive(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// Translucent selection highlight.
    static let selection = Surface.selection
    /// The tint for system controls (switches, progress bars): a mid grey
    /// that holds a white knob in light and dark.
    static let accent = Color.adaptive(light: 0x4A4A4D, dark: 0x8A8A8E)
    static let ok = Color.secondary

    /// Chart and storage segments, most to least prominent.
    static let ramp: [Color] = [
        .adaptive(light: 0x3E4044, dark: 0xF3F5F7),
        .adaptive(light: 0x5E6166, dark: 0xC4C7CB),
        .adaptive(light: 0x8F9297, dark: 0x8F9297),
        .adaptive(light: 0xB4B7BB, dark: 0x5E6166),
        .adaptive(light: 0xD6D8DB, dark: 0x3E4044),
    ]
}

// MARK: - Clean card, rows and pills

extension View {
    /// The mockups' window card: white (or #232325), a hairline edge, a
    /// soft shadow.
    func cleanCard(radius: CGFloat = 14, shadow: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(shape.fill(Surface.card))
            .overlay(shape.strokeBorder(Surface.line, lineWidth: 1))
            .shadow(color: .black.opacity(shadow ? 0.06 : 0), radius: 14, y: 6)
    }
}

/// A one-pixel line between rows.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Surface.line).frame(height: 1)
    }
}

/// A row for a clean list: leading icon, name over a grey second line, and
/// anything on the right. Rows in a card are separated with `Hairline`.
struct CleanRow<Trailing: View>: View {
    var icon: String
    var title: String
    var subtitle: String?
    var iconColor: Color = Color.secondary
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(iconColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
    }
}

/// An outlined pill: a hairline edge on a white (or #2C2C2E) fill, 13 pt
/// medium text and an optional small symbol, like the mockups' "Restore".
struct OutlinePillStyle: ButtonStyle {
    var circle = false
    var small = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        PillLabel(configuration: configuration, circle: circle, small: small, isEnabled: isEnabled)
    }

    private struct PillLabel: View {
        let configuration: Configuration
        let circle: Bool
        let small: Bool
        let isEnabled: Bool
        @State private var hovering = false

        var body: some View {
            let fill = hovering || configuration.isPressed ? Surface.hover : Color.clear
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(configuration.role == .destructive ? Theme.danger : Color.primary)
                .padding(.horizontal, circle ? 0 : (small ? 11 : 14))
                .frame(minWidth: circle ? 30 : nil, minHeight: circle ? 30 : (small ? 28 : 32))
                .background {
                    if circle {
                        Circle().fill(Surface.raised)
                        Circle().fill(fill)
                    } else {
                        Capsule().fill(Surface.raised)
                        Capsule().fill(fill)
                    }
                }
                .overlay {
                    if circle { Circle().strokeBorder(Surface.line, lineWidth: 1) }
                    else { Capsule().strokeBorder(Surface.line, lineWidth: 1) }
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

/// A text field in the clean look: a hairline-edged rounded box, no
/// system focus ring (that one takes the system accent colour); focus
/// darkens the edge.
struct CleanFieldStyle: ViewModifier {
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Surface.wash))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(focused ? Color.primary.opacity(0.35) : Surface.line, lineWidth: 1))
            .noFocusRing()
    }
}

extension View {
    func cleanField() -> some View { modifier(CleanFieldStyle()) }

    /// Hides the system focus ring, which is drawn in the accent colour.
    @ViewBuilder
    func noFocusRing() -> some View {
        if #available(macOS 14.0, *) { self.focusEffectDisabled() } else { self }
    }

    /// No zebra stripes in a Table or List.
    @ViewBuilder
    func noStripes() -> some View {
        if #available(macOS 14.4, *) { self.alternatingRowBackgrounds(.disabled) } else { self }
    }

    /// Foreground colour for a selected row: the system turns text white
    /// on its accent highlight; ours is a light grey, so keep it normal.
    @ViewBuilder
    func standardProminence() -> some View {
        if #available(macOS 14.0, *) { environment(\.backgroundProminence, .standard) } else { self }
    }
}

/// Makes text selection in text fields a neutral grey instead of the
/// system accent colour, without touching the system accent itself (which
/// would also change the window's traffic lights).
enum NeutralTextSelection {
    @MainActor
    static func install() {
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow else { return }
            Task { @MainActor in apply(to: w) }
        }
    }

    @MainActor
    static func apply(to w: NSWindow) {
        guard let editor = w.fieldEditor(true, for: nil) as? NSTextView else { return }
        let grey = NSColor(name: nil) { a in
            a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.22) : NSColor(white: 0, alpha: 0.15)
        }
        editor.selectedTextAttributes = [.backgroundColor: grey, .foregroundColor: NSColor.labelColor]
        editor.insertionPointColor = .labelColor
    }
}

enum Fmt {
    static func bytes(_ n: Int64) -> String {
        if n <= 0 { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func duration(_ seconds: Double) -> String {
        let f = DateComponentsFormatter()
        let s = max(1, seconds)
        f.allowedUnits = s >= 3600 ? [.hour, .minute] : (s >= 60 ? [.minute, .second] : [.second])
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return f.string(from: s) ?? ""
    }

    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }

    static func date(_ d: Date?) -> String {
        guard let d, d.timeIntervalSince1970 > 0 else { return "—" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    /// "Today, 2:18 PM", "Yesterday, 11:40 PM", "Dec 9, 6:05 PM".
    static func friendlyDate(_ d: Date) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today, \(time)" }
        if cal.isDateInYesterday(d) { return "Yesterday, \(time)" }
        return d.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
    }

    static func items(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }
}

struct AppLogo: View {
    var size: CGFloat = 48
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// Small rounded pill label, used for Offline / Online / Current / 0 B on Mac.
struct Badge: View {
    var text: String
    var filled: Bool
    var tone: Tone = .accent
    var icon: String? = nil

    enum Tone {
        case accent, green, neutral, warn
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(fg)
        .background(Capsule().fill(bg))
    }

    private var fg: Color {
        if filled {
            switch tone {
            case .accent: return Palette.onInk
            case .green: return Color.primary.opacity(0.85)
            case .neutral: return Color.primary.opacity(0.85)
            case .warn: return Color.secondary
            }
        } else {
            return Color.secondary
        }
    }

    private var bg: Color {
        if filled {
            switch tone {
            case .accent: return Palette.ink
            case .green: return Color.primary.opacity(0.10)
            case .neutral: return Color.primary.opacity(0.10)
            case .warn: return Color.primary.opacity(0.08)
            }
        } else {
            return Color.primary.opacity(0.07)
        }
    }
}

struct Callout: View {
    var systemImage: String
    var title: String
    var text: String
    var tint: Color = .secondary
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .font(.system(size: 15, weight: .regular))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Surface.wash))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Surface.line, lineWidth: 1))
    }
}

struct ErrorLine: View {
    var text: String?
    var body: some View {
        if let text, !text.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.danger)
                    .font(.system(size: 12))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.danger.opacity(0.08)))
        }
    }
}

func fileIcon(_ name: String, isDir: Bool) -> String {
    if isDir { return "folder.fill" }
    switch (name as NSString).pathExtension.lowercased() {
    case "mp4", "mov", "mkv", "avi", "m4v", "webm": return "film"
    case "mp3", "m4a", "wav", "flac", "aac": return "music.note"
    case "jpg", "jpeg", "png", "heic", "gif", "tiff", "webp", "raw": return "photo"
    case "pdf": return "doc.richtext"
    case "zip", "gz", "tar", "7z", "dmg", "rar": return "archivebox"
    case "txt", "md", "rtf": return "doc.text"
    case "key", "ppt", "pptx": return "rectangle.on.rectangle"
    case "numbers", "xls", "xlsx", "csv": return "tablecells"
    case "pages", "doc", "docx": return "doc.text"
    case "swift", "go", "js", "ts", "py", "c", "h", "rs", "json", "html", "css": return "chevron.left.forwardslash.chevron.right"
    default: return "doc"
    }
}
