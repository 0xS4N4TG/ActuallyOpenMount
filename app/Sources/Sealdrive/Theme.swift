import AppKit
import SwiftUI

/// Older names for the neutral palette, kept so call sites stay put.
/// Nothing here has a hue except `green` (connected / on this Mac),
/// `warn` and `danger`.
enum Theme {
    static let canvas = Color(red: 0.122, green: 0.122, blue: 0.122)          // #1F1F1F
    static let nsCanvas = NSColor(red: 0.122, green: 0.122, blue: 0.122, alpha: 1)
    static let sidebar = Color(red: 0.094, green: 0.094, blue: 0.098)         // #181819
    static let surface = Color(red: 0.165, green: 0.165, blue: 0.173)         // #2A2A2C
    static let surfaceElevated = Color(red: 0.200, green: 0.200, blue: 0.212) // #333336
    static let lightCard = Color(red: 0.953, green: 0.961, blue: 0.969)       // #F3F5F7
    static let lightCardSubtle = Color(red: 0.914, green: 0.925, blue: 0.937) // #E9ECEF
    static let inkDark = Color(red: 0.102, green: 0.106, blue: 0.118)         // #1A1B1E
    static let inkMuted = Color(red: 0.420, green: 0.447, blue: 0.502)        // #6B7280
    /// Hairlines that work on light and dark.
    static let border = Color.primary.opacity(0.08)
    static let lightBorder = Color.black.opacity(0.07)

    /// The app's accent is graphite, never the system's colour.
    static let accent = Palette.accent
    static let deep = Palette.ink
    static let soft = Palette.selection
    static let green = Color(red: 0.133, green: 0.773, blue: 0.369)           // #22C55E
    static let greenInk = Color(red: 0.086, green: 0.502, blue: 0.239)        // #16803D
    static let greenSoft = Color(red: 0.133, green: 0.773, blue: 0.369).opacity(0.16)
    static let warn = Color(red: 0.961, green: 0.620, blue: 0.043)            // #F59E0B
    static let danger = Color(red: 0.937, green: 0.267, blue: 0.267)          // #EF4444
    static let nsAccent = NSColor(srgbRed: 0.42, green: 0.43, blue: 0.45, alpha: 1)
}

/// Lockling's own accent: graphite, whatever accent colour the person
/// picked in System Settings.
///
/// `NSAccentColorName` (an asset-catalog AccentColor) only applies when
/// the system accent is Multicolor, and SwiftUI's `.tint` doesn't reach
/// AppKit-drawn things such as the sidebar's selection, focus rings,
/// text selection and menu highlights. AppKit reads `AppleAccentColor`
/// and `AppleHighlightColor` through NSUserDefaults, where the argument
/// domain is searched before NSGlobalDomain, so setting them there before
/// NSApplication starts makes every control graphite for this process
/// only. Nothing is written to disk. -1 is Graphite; the highlight grey
/// gives a light grey text selection in light mode and a mid grey in dark.
enum AppAccent {
    static func install() {
        let d = UserDefaults.standard
        var args = d.volatileDomain(forName: UserDefaults.argumentDomain)
        args["AppleAccentColor"] = -1
        args["AppleHighlightColor"] = "0.600000 0.600000 0.600000 Other"
        d.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
    }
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
}

/// The neutral palette: #1F1F1F and #F3F5F7 with greys between, no hue.
/// In dark mode the "accent" (ink) is #F3F5F7 on #1F1F1F; in light mode
/// it flips so the same controls stay readable. Green is only for the
/// connected / on-this-Mac status; red only for destructive actions.
enum Palette {
    static let dark = Color(hex: 0x1F1F1F)
    static let light = Color(hex: 0xF3F5F7)
    /// Primary fills, checkboxes, selection rings, the tint.
    static let ink = Color.adaptive(light: 0x1F1F1F, dark: 0xF3F5F7)
    /// Text and icons on an `ink` fill.
    static let onInk = Color.adaptive(light: 0xF3F5F7, dark: 0x1F1F1F)
    /// Translucent selection highlight.
    static let selection = ink.opacity(0.14)
    /// The tint for system controls (switches, checkboxes, spinners,
    /// sidebar): a graphite that holds white text in light and dark.
    static let accent = Color.adaptive(light: 0x66696E, dark: 0x6B6E73)
    static let ok = Color.green

    /// Chart and storage segments, most to least prominent.
    static let ramp: [Color] = [
        .adaptive(light: 0x3E4044, dark: 0xF3F5F7),
        .adaptive(light: 0x5E6166, dark: 0xC4C7CB),
        .adaptive(light: 0x8F9297, dark: 0x8F9297),
        .adaptive(light: 0xB4B7BB, dark: 0x5E6166),
        .adaptive(light: 0xD6D8DB, dark: 0x3E4044),
    ]

    /// Folder icon backs, picked per folder name.
    static let folderBacks: [Color] = [
        Color(hex: 0xE9EBEE), Color(hex: 0xC6C9CD), Color(hex: 0x8E9196), Color(hex: 0x5C5F63), Color(hex: 0x3D3F42),
    ]

    static func folderBack(for name: String) -> Color {
        let hash = name.unicodeScalars.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1.value) }
        return folderBacks[Int(UInt(bitPattern: hash) % UInt(folderBacks.count))]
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
            case .green: return Theme.greenInk
            case .neutral: return Color.primary.opacity(0.85)
            case .warn: return Theme.warn
            }
        } else {
            return Color.secondary
        }
    }

    private var bg: Color {
        if filled {
            switch tone {
            case .accent: return Palette.ink
            case .green: return Theme.greenSoft
            case .neutral: return Color.primary.opacity(0.10)
            case .warn: return Theme.warn.opacity(0.18)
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
    var tint: Color = Theme.warn
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1))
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
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.danger.opacity(0.12)))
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
    case "pages", "doc", "docx": return "doc.text.fill"
    case "swift", "go", "js", "ts", "py", "c", "h", "rs", "json", "html", "css": return "chevron.left.forwardslash.chevron.right"
    default: return "doc"
    }
}
