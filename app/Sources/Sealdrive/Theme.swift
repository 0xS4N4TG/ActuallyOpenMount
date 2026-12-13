import AppKit
import SwiftUI

/// Sealdrive's own look: deep sea teal on calm neutrals.
enum Theme {
    static let accent = Color(red: 0.05, green: 0.56, blue: 0.51)
    static let deep = Color(red: 0.04, green: 0.22, blue: 0.25)
    static let soft = Color(red: 0.05, green: 0.56, blue: 0.51).opacity(0.10)
    static let warn = Color(red: 0.86, green: 0.47, blue: 0.10)
    static let nsAccent = NSColor(red: 0.05, green: 0.56, blue: 0.51, alpha: 1)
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

/// Small rounded label, used for Offline / Online / Current.
struct Badge: View {
    var text: String
    var filled: Bool
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(filled ? Color.white : Color.secondary)
            .background(Capsule().fill(filled ? Theme.accent : Color.secondary.opacity(0.15)))
    }
}

struct Callout: View {
    var systemImage: String
    var title: String
    var text: String
    var tint: Color = Theme.warn
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(tint).font(.system(size: 15))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.25)))
    }
}

struct ErrorLine: View {
    var text: String?
    var body: some View {
        if let text, !text.isEmpty {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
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
