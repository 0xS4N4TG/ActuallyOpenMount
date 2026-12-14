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

    /// Adds the drive up from the engine's item list on this Mac: one
    /// local request for the whole drive. It used to list every folder
    /// over the network, one after another, and stop at 2,000 items.
    func refresh(model: AppModel, force: Bool = false) async {
        guard model.status.connected, !loading else { return }
        if !force, !partial, let updated, Date().timeIntervalSince(updated) < 300 { return }
        loading = true
        defer { loading = false }
        guard let t = try? await model.engine.get("/stats") as DriveTotals else { return }
        var bytes: [Kind: Int64] = [:]
        for (ext, n) in t.byExt ?? [:] {
            bytes[Kind.of("x." + ext), default: 0] += n
        }
        let list = Kind.allCases.compactMap { k in bytes[k].flatMap { $0 > 0 ? Slice(kind: k, bytes: $0) : nil } }
        slices = list.sorted { $0.bytes > $1.bytes }
        total = list.reduce(0) { $0 + $1.bytes }
        // Not complete until the engine has listed the whole drive once
        // since it started; the numbers are then from the last run.
        partial = !t.complete
        updated = Date()
    }
}

// MARK: - Statistics card

/// "Statistics": a pastel pie, one wedge per kind of file, with even
/// gaps between wedges and rounded corners, and a legend beside it (or
/// under it when the card is narrow).
struct StatisticsCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var stats = DriveStats.shared
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Pastel yellow, mint and pink for the named kinds; the neutral grey
    /// is always "Other". Only charts use these.
    static let pastels: [Color] = [Color(hex: 0xF4F0B8), Color(hex: 0xD3E9EA), Color(hex: 0xFFC9E4)]
    static let neutral = Color(hex: 0xE3E5E8)

    /// The colour of the `index`th slice of `pieSlices`, so the pie, its
    /// legend and the storage bar always agree.
    static func color(_ s: DriveStats.Slice, at index: Int) -> Color {
        s.kind == .other ? neutral : pastels[index % pastels.count]
    }

    private var dateLine: String {
        guard let d = stats.updated else { return stats.loading ? "Counting…" : "Not counted yet" }
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yy"
        return f.string(from: d)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Same header line as the Storage card beside it.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Statistics").font(.headline)
                Text(dateLine)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.opacity)
                Spacer()
                if stats.loading {
                    ProgressView().controlSize(.small)
                        .transition(.opacity)
                }
                Menu {
                    Button("Count Again") { refresh() }
                        .disabled(stats.loading)
                    if stats.partial {
                        Text("Still listing the drive; these are the last known numbers")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Count again")
                .accessibilityLabel("More")
            }

            Group {
                if stats.slices.isEmpty {
                    Text(stats.loading ? "Counting your files…" : "No files yet")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    StatisticsChart(slices: Self.pieSlices(stats.slices), shown: shown)
                        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.8),
                                   value: stats.slices)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .liquidGlassSurface(cornerRadius: 22)
        .animation(.easeOut(duration: 0.2), value: stats.loading)
        .task {
            await stats.refresh(model: model)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.78)) {
                shown = true
            }
        }
    }

    /// Kinds under 6% (or past the third) fold into Other, so the pie
    /// shows at most four wedges and never a pile of slivers.
    static func pieSlices(_ all: [DriveStats.Slice]) -> [DriveStats.Slice] {
        let all = all.filter { $0.bytes > 0 }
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

/// The pie and its legend. Side by side when there's room, the legend
/// under the pie when the card is narrow.
struct StatisticsChart: View {
    var slices: [DriveStats.Slice]
    var shown: Bool
    var pieSize: CGFloat = 136

    private var total: Int64 { max(1, slices.reduce(Int64(0)) { $0 + $1.bytes }) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 22) {
                pie
                legend.frame(maxWidth: 190)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 16) {
                pie
                legend.frame(maxWidth: 240)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var pie: some View {
        PastelPie(slices: slices, colors: slices.indices.map { StatisticsCard.color(slices[$0], at: $0) }, shown: shown)
            .frame(width: pieSize, height: pieSize)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(slices.enumerated()), id: \.element.id) { i, s in
                HStack(spacing: 9) {
                    LegendSwatch(color: StatisticsCard.color(s, at: i))
                    Text(s.kind.rawValue)
                        .lineLimit(1)
                    Spacer(minLength: 10)
                    Text(percent(s))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Whole percents, but never "0%" for something that's there.
    private func percent(_ s: DriveStats.Slice) -> String {
        let p = Double(s.bytes) / Double(total) * 100
        if p > 0 && p < 1 { return "<1%" }
        return "\(Int(p.rounded()))%"
    }
}

/// A legend dot in a chart pastel, with a hairline so the light pastels
/// still show on a light card.
struct LegendSwatch: View {
    var color: Color
    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .frame(width: 10, height: 10)
    }
}

/// The pie itself: wedges share one centre and one radius, with the
/// same clear gap along every cut and rounded corners. Every wedge is
/// drawn at least `minSweep` degrees wide so a small one keeps a visible
/// body; the legend carries the true numbers. Wedges grow in from their
/// middles (and to new sizes) with a spring.
struct PastelPie: View {
    var slices: [DriveStats.Slice]
    var colors: [Color]
    var shown: Bool
    /// Clear space between neighbours, and the corner radius.
    var gap: CGFloat = 5
    var corner: CGFloat = 5
    var minSweep: Double = 26

    /// Start and sweep of each wedge in degrees, clockwise from 12 o'clock.
    private func layout() -> [(start: Double, sweep: Double)] {
        let values = slices.map { Double(max(0, $0.bytes)) }
        let total = values.reduce(0, +)
        guard total > 0 else { return [] }
        var sweeps = values.map { $0 / total * 360 }
        // Raise small wedges to the minimum, taking the difference from the
        // others in proportion to their size. Repeat in case that pushes
        // another under the minimum.
        if sweeps.count > 1 {
            for _ in 0..<sweeps.count {
                let small = Set(sweeps.indices.filter { sweeps[$0] < minSweep - 0.001 })
                if small.isEmpty { break }
                let need = small.reduce(0.0) { $0 + (minSweep - sweeps[$1]) }
                let bigTotal = sweeps.indices.filter { !small.contains($0) }.reduce(0.0) { $0 + sweeps[$1] }
                guard bigTotal > need else { break }
                for i in sweeps.indices {
                    sweeps[i] = small.contains(i) ? minSweep : sweeps[i] - need * sweeps[i] / bigTotal
                }
            }
        }
        // Start the first (largest) wedge so the pie sits balanced: the
        // largest wedge centred on the left, the rest fanning round the right.
        var at = 270 - sweeps[0] / 2
        return sweeps.map { sw in defer { at += sw }; return (at, sw) }
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let parts = layout()
            let single = parts.count == 1
            ZStack {
                ForEach(Array(zip(slices, parts).enumerated()), id: \.element.0.id) { i, pair in
                    let (s, p) = pair
                    let mid = p.start + p.sweep / 2
                    let wedge = PieWedge(start: shown ? p.start : mid,
                                         end: shown ? p.start + p.sweep : mid,
                                         radius: side / 2,
                                         inset: single ? 0 : gap / 2,
                                         corner: corner)
                    let color = colors[i % max(colors.count, 1)]
                    ZStack {
                        // A hairline just outside the wedge, so light pastels
                        // keep an edge on a light card.
                        wedge.stroke(Color.primary.opacity(0.13),
                                     style: StrokeStyle(lineWidth: corner * 2 + 1, lineJoin: .round))
                        wedge.fill(color)
                        wedge.stroke(color, style: StrokeStyle(lineWidth: corner * 2, lineJoin: .round))
                    }
                    .help("\(s.kind.rawValue): \(Fmt.bytes(s.bytes))")
                    .accessibilityElement()
                    .accessibilityLabel("\(s.kind.rawValue), \(Fmt.bytes(s.bytes))")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(1)
    }
}

/// One pie wedge, angles in degrees clockwise from 12 o'clock.
///
/// The path is the wedge's core: the sector of `radius - corner`, with
/// each straight edge moved `inset + corner` in from its cut. Filling it
/// and stroking it `corner * 2` wide (round joins) gives a wedge of
/// `radius` with every corner rounded by `corner` and exactly `inset`
/// of clear space either side of each cut, so the gap between any two
/// neighbours is `2 * inset` along its whole length.
struct PieWedge: Shape {
    var start: Double
    var end: Double
    var radius: CGFloat
    var inset: CGFloat
    var corner: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, CGFloat> {
        get { AnimatablePair(AnimatablePair(start, end), radius) }
        set { start = newValue.first.first; end = newValue.first.second; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let ro = radius - corner
        var p = Path()
        let sweep = end - start
        guard sweep > 0.01, ro > 0 else { return p }

        func pt(_ deg: Double, _ r: CGFloat) -> CGPoint {
            let a = deg * .pi / 180
            return CGPoint(x: c.x + r * CGFloat(sin(a)), y: c.y - r * CGFloat(cos(a)))
        }
        func arc(_ from: Double, _ to: Double, _ r: CGFloat) {
            let steps = max(2, Int(abs(to - from) / 2))
            for k in 1...steps { p.addLine(to: pt(from + (to - from) * Double(k) / Double(steps), r)) }
        }

        if sweep >= 359.9 {
            p.addEllipse(in: CGRect(x: c.x - ro, y: c.y - ro, width: ro * 2, height: ro * 2))
            return p
        }

        let off = inset + corner              // core edge to the cut
        guard off < ro else { return p }
        let outerTrim = asin(Double(off / ro)) * 180 / .pi
        let a0 = start + outerTrim, a1 = end - outerTrim
        let half = sweep / 2
        if half < 90 {
            // The two edges meet on the bisector.
            let apex = off / CGFloat(sin(half * .pi / 180))
            guard a1 > a0, apex < ro * 0.92 else {
                // Too thin to draw a body: a small round dot keeps it visible.
                let r = max(0.5, min(corner, ro * 0.1))
                let m = pt(start + half, max(apex, ro * 0.7))
                p.addEllipse(in: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2))
                return p
            }
            p.move(to: pt(start + half, apex))
            p.addLine(to: pt(a0, ro))
            arc(a0, a1, ro)
            p.closeSubpath()
        } else {
            // Wide wedge: the edges stop `off` from the centre and a small
            // arc round the centre joins them.
            p.move(to: pt(start + 90, off))
            p.addLine(to: pt(a0, ro))
            arc(a0, a1, ro)
            p.addLine(to: pt(end - 90, off))
            if end - 90 > start + 90 { arc(end - 90, start + 90, off) }
            p.closeSubpath()
        }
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

    /// The same groups and colours as the Statistics pie, then the rest of
    /// the Drive in a mid grey.
    private var parts: [Part] {
        let pie = StatisticsCard.pieSlices(stats.slices)
        var list = pie.enumerated().map { i, s in
            Part(id: s.kind.rawValue, bytes: s.bytes, color: StatisticsCard.color(s, at: i))
        }
        if let a = model.account {
            let rest = a.usageBytes - stats.total
            if rest > 0 {
                list.append(Part(id: list.isEmpty ? "Used" : "Other Drive files", bytes: rest, color: Palette.ramp[2]))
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    Capsule().fill(p.color)
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                        .frame(width: widths[i])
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
            LegendSwatch(color: color)
            Text(name)
            Spacer()
            Text(size)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.callout)
    }
}
