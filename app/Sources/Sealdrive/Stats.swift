import SwiftUI

// MARK: - Data

/// What the drive holds, by kind, from walking the folders once (at most
/// 2,000 items) and caching the result for a few minutes. The engine has
/// no totals call, so this lists folder by folder in the background.
@MainActor
final class DriveStats: ObservableObject {
    static let shared = DriveStats()

    enum Kind: String, CaseIterable, Identifiable {
        case videos = "Videos", images = "Images", documents = "Documents", archives = "Archives", other = "Other"
        var id: String { rawValue }

        static func of(_ name: String) -> Kind {
            switch (name as NSString).pathExtension.lowercased() {
            case "mp4", "mov", "mkv", "avi", "m4v", "webm": return .videos
            case "jpg", "jpeg", "png", "heic", "gif", "tiff", "webp", "raw", "dng", "svg": return .images
            case "pdf", "txt", "md", "rtf", "doc", "docx", "pages", "key", "ppt", "pptx",
                 "numbers", "xls", "xlsx", "csv", "odt", "epub": return .documents
            case "zip", "gz", "tar", "7z", "dmg", "rar", "bz2", "xz": return .archives
            default: return .other
            }
        }
    }

    struct Slice: Identifiable, Equatable {
        var kind: Kind
        var bytes: Int64
        var id: String { kind.id }
    }

    @Published private(set) var slices: [Slice] = []
    @Published private(set) var total: Int64 = 0
    @Published private(set) var updated: Date?
    @Published private(set) var loading = false
    /// True when the walk stopped at the item limit.
    @Published private(set) var partial = false

    static let itemLimit = 2_000

    func refresh(model: AppModel, force: Bool = false) async {
        guard model.status.connected, !loading else { return }
        if !force, let updated, Date().timeIntervalSince(updated) < 300 { return }
        loading = true
        defer { loading = false }
        var bytes: [Kind: Int64] = [:]
        var queue = [""]
        var seen = 0
        var stopped = false
        while !queue.isEmpty {
            let path = queue.removeFirst()
            guard let items = try? await model.list(path) else { continue }
            for item in items {
                seen += 1
                if item.isDir { queue.append(item.path) } else { bytes[Kind.of(item.name), default: 0] += item.size }
            }
            if seen >= Self.itemLimit { stopped = true; break }
        }
        let list = Kind.allCases.compactMap { k in bytes[k].flatMap { $0 > 0 ? Slice(kind: k, bytes: $0) : nil } }
        slices = list.sorted { $0.bytes > $1.bytes }
        total = list.reduce(0) { $0 + $1.bytes }
        partial = stopped
        updated = Date()
    }
}

// MARK: - Statistics card

/// "Statistics": a solid exploded pie in pastels, one wedge per kind of
/// file, each pushed out along its middle with fully rounded corners.
/// The biggest kind gets the biggest radius.
struct StatisticsCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var stats = DriveStats.shared
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let pastels: [Color] = [Color(hex: 0xF4F0B8), Color(hex: 0xD3E9EA), Color(hex: 0xFFC9E4), Color(hex: 0xE3E5E8)]

    private var dateLine: String {
        guard let d = stats.updated else { return stats.loading ? "Counting…" : "Not counted yet" }
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yy"
        return f.string(from: d)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Statistics")
                        .font(.system(size: 19, weight: .semibold))
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(dateLine)
                            .monospacedDigit()
                            .contentTransition(.opacity)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Count Again") { refresh() }
                    if stats.partial {
                        Text("Counted the first \(DriveStats.itemLimit) items")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
            }

            ZStack {
                if stats.slices.isEmpty {
                    Text(stats.loading ? "Counting your files…" : "No files yet")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let pie = Self.pieSlices(stats.slices)
                    let total = max(1, pie.reduce(Int64(0)) { $0 + $1.bytes })
                    HStack(alignment: .center, spacing: 22) {
                        ExplodedPie(slices: pie, colors: Self.pastels, shown: shown)
                            .frame(width: 170, height: 170)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(pie.enumerated()), id: \.element.id) { i, s in
                                HStack(spacing: 8) {
                                    Circle().fill(Self.pastels[i % Self.pastels.count]).frame(width: 10, height: 10)
                                    Text(s.kind.rawValue)
                                    Spacer(minLength: 8)
                                    Text("\(Int((Double(s.bytes) / Double(total) * 100).rounded()))%")
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                .font(.callout)
                            }
                        }
                        .frame(maxWidth: 170)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.8),
                                   value: stats.slices)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 190)
            .overlay(alignment: .bottomTrailing) {
                Button(action: refresh) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 36, height: 36)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                        .contentShape(Circle())
                        .rotationEffect(.degrees(stats.loading && !reduceMotion ? 360 : 0))
                        .animation(stats.loading && !reduceMotion
                                   ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                                   value: stats.loading)
                }
                .buttonStyle(.plain)
                .disabled(stats.loading)
                .help("Count again")
                .accessibilityLabel("Count again")
            }
        }
        .padding(20)
        .liquidGlassSurface(cornerRadius: 22)
        .task {
            await stats.refresh(model: model)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.78)) {
                shown = true
            }
        }
    }

    /// Kinds under 6% (or past the fourth) fold into Other, so the pie
    /// never shows slivers that pile into each other.
    static func pieSlices(_ all: [DriveStats.Slice]) -> [DriveStats.Slice] {
        let total = max(1, all.reduce(Int64(0)) { $0 + $1.bytes })
        var keep: [DriveStats.Slice] = []
        var other: Int64 = 0
        for s in all.sorted(by: { $0.bytes > $1.bytes }) {
            if s.kind != .other, keep.count < 3, Double(s.bytes) / Double(total) >= 0.06 {
                keep.append(s)
            } else {
                other += s.bytes
            }
        }
        if other > 0 { keep.append(.init(kind: .other, bytes: other)) }
        return keep
    }

    private func refresh() {
        Task { await stats.refresh(model: model, force: true) }
    }
}

/// The pie itself. Wedges animate in (and to new sizes) with a spring.
struct ExplodedPie: View {
    var slices: [DriveStats.Slice]
    var colors: [Color]
    var shown: Bool
    /// Round-corner stroke, and the clear space kept between neighbours.
    var stroke: CGFloat = 7
    var gap: CGFloat = 5

    /// Angles as drawn: every wedge gets at least `minSweep` degrees so a
    /// sliver stays visible and has room for its gap; the legend carries
    /// the true numbers.
    private func layout() -> [(start: Double, sweep: Double)] {
        let total = Double(max(1, slices.reduce(Int64(0)) { $0 + $1.bytes }))
        guard slices.count > 1 else { return slices.map { _ in (0, 360) } }
        let minSweep = 28.0
        var sweeps = slices.map { Double($0.bytes) / total * 360 }
        let small = sweeps.indices.filter { sweeps[$0] < minSweep }
        let borrowed = small.reduce(0.0) { $0 + (minSweep - sweeps[$1]) }
        let bigTotal = sweeps.indices.filter { !small.contains($0) }.reduce(0.0) { $0 + sweeps[$1] }
        for i in sweeps.indices {
            sweeps[i] = small.contains(i) ? minSweep : sweeps[i] - borrowed * sweeps[i] / max(bigTotal, 1)
        }
        var at = 0.0
        return sweeps.map { sw in defer { at += sw }; return (at, sw) }
    }

    /// Biggest kind is drawn largest, the next a bit smaller, the rest smaller still.
    private func radius(rank: Int) -> CGFloat { [1.0, 0.86, 0.74][min(rank, 2)] }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let parts = layout()
            // Push each wedge out along its bisector so both straight edges
            // sit `gap/2 + stroke/2` from the dividing line: the space between
            // any two neighbours is then the same along its whole length.
            let clear = (gap + stroke) / 2
            let pushes: [CGFloat] = parts.map { p in
                guard slices.count > 1 else { return 0 }
                let half = min(p.sweep, 180) / 2 * .pi / 180
                return clear / CGFloat(max(sin(half), 0.2))
            }
            // Largest radius unit that keeps every wedge inside the frame.
            let unit = parts.indices.map { i in
                (side / 2 - pushes[i] - stroke / 2) / radius(rank: i)
            }.min() ?? side / 2
            ZStack {
                ForEach(Array(slices.enumerated()), id: \.element.id) { i, s in
                    let p = parts[i]
                    let mid = (p.start + p.sweep / 2 - 90) * .pi / 180
                    let color = colors[i % colors.count]
                    let r = max(1, radius(rank: i) * unit)
                    let wedge = Wedge(start: shown ? p.start : p.start + p.sweep / 2,
                                      end: shown ? p.start + p.sweep : p.start + p.sweep / 2,
                                      radius: r)
                    wedge.fill(color)
                        .overlay(wedge.stroke(color, style: StrokeStyle(lineWidth: stroke, lineJoin: .round)))
                        .offset(x: cos(mid) * pushes[i], y: sin(mid) * pushes[i])
                        .help("\(s.kind.rawValue): \(Fmt.bytes(s.bytes))")
                        .accessibilityLabel("\(s.kind.rawValue), \(Fmt.bytes(s.bytes))")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A pie wedge from the centre, angles in degrees clockwise from 12 o'clock.
struct Wedge: Shape {
    var start: Double
    var end: Double
    var radius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, CGFloat> {
        get { AnimatablePair(AnimatablePair(start, end), radius) }
        set { start = newValue.first.first; end = newValue.first.second; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        guard end > start else { return p }
        if end - start >= 359.9 {
            p.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            return p
        }
        p.move(to: c)
        p.addArc(center: c, radius: radius, startAngle: .degrees(start - 90), endAngle: .degrees(end - 90), clockwise: false)
        p.closeSubpath()
        return p
    }
}

// MARK: - Storage card

/// Google Drive space as a thick bar of rounded blocks, one per kind of
/// file in Sealdrive plus the rest of the Drive, then the free space;
/// a legend with sizes; and what's on this Mac on its own line.
struct StorageCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var stats = DriveStats.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Part: Identifiable {
        var id: String
        var bytes: Int64
        var color: Color
    }

    private var parts: [Part] {
        var list = stats.slices.enumerated().map { i, s in
            Part(id: s.kind.rawValue, bytes: s.bytes, color: Palette.ramp[min(i, Palette.ramp.count - 1)])
        }
        if let a = model.account {
            let rest = a.usageBytes - stats.total
            if rest > 0 {
                list.append(Part(id: list.isEmpty ? "Used" : "Other Drive files", bytes: rest,
                                 color: Palette.ramp[Palette.ramp.count - 1]))
            }
        }
        return list
    }

    var body: some View {
        let a = model.account
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Storage").font(.headline)
                if let a, a.limitBytes > 0 {
                    Text("\(Fmt.bytes(a.usageBytes)) of \(Fmt.bytes(a.limitBytes))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
            }
            if let a, a.limitBytes > 0 {
                bar(limit: a.limitBytes)
            }
            VStack(spacing: 9) {
                ForEach(parts) { p in
                    legendRow(p.id, Fmt.bytes(p.bytes), color: p.color)
                }
                legendRow("On this Mac", Fmt.bytes(model.finder.onMacBytes), color: Color.primary.opacity(0.25))
                    .opacity(0.6)
            }
            Text("Files you haven't opened take no space on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .liquidGlassSurface(cornerRadius: 22)
    }

    private func bar(limit: Int64) -> some View {
        GeometryReader { geo in
            let gap: CGFloat = 4
            let h: CGFloat = 14
            let parts = self.parts
            let usable = geo.size.width - gap * CGFloat(parts.count)
            let widths = parts.map { max(h, usable * CGFloat(Double($0.bytes) / Double(limit))) }
            HStack(spacing: gap) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                    Capsule().fill(p.color).frame(width: widths[i])
                }
                Capsule().fill(Color.primary.opacity(0.08))
            }
        }
        .frame(height: 14)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.9), value: parts.map(\.bytes))
        .accessibilityElement()
        .accessibilityLabel("Google Drive storage")
    }

    private func legendRow(_ name: String, _ size: String, color: Color) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 11, height: 11)
            Text(name)
            Spacer()
            Text(size)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.callout)
    }
}
