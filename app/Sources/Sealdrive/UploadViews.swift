import SwiftUI
import UniformTypeIdentifiers

// MARK: - Upload progress

/// Upload progress as one thick pill: a solid #F3F5F7 fill with fine
/// diagonal lines, the percentage and file name drawn twice (dark over the
/// fill, light over the track, each masked to its part), a soft fizz of
/// bubbles at the fill's edge, and an optional pause button at the end.
///
/// The engine has no per-file cancel, so there is no cancel button.
struct UploadPill: View {
    @EnvironmentObject var model: AppModel
    var height: CGFloat = 56
    var showsControls = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double {
        let s = model.status
        guard s.uploadBytes > 0 else { return 0 }
        return min(1, max(0, Double(s.uploadDone) / Double(s.uploadBytes)))
    }

    private var fileLine: String {
        let s = model.status
        let n = max(s.uploadList.count, s.pendingUploads)
        guard let first = s.uploadList.first else {
            return n == 1 ? "1 file" : "\(n) files"
        }
        let name = (first.name as NSString).lastPathComponent
        return n > 1 ? "\(name) · \(n - 1) more" : name
    }

    var body: some View {
        let paused = model.status.paused
        let fill: Color = paused ? Palette.ink.opacity(0.6) : Palette.ink
        GeometryReader { geo in
            let controls: CGFloat = showsControls ? height * 0.78 : 0
            let track = max(height, geo.size.width - controls)
            let fillWidth = height + (track - height) * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                label
                    .foregroundStyle(.primary)
                    .frame(width: track, alignment: .leading)
                    .mask(alignment: .trailing) { Rectangle().frame(width: max(0, track - fillWidth + 1)) }
                Capsule()
                    .fill(fill)
                    .overlay(Hairlines().allowsHitTesting(false))
                    .clipShape(Capsule())
                    .frame(width: fillWidth)
                Fizz(active: !paused && !reduceMotion, height: height)
                    .frame(width: 70, height: height)
                    .offset(x: fillWidth - 52)
                    .allowsHitTesting(false)
                label
                    .foregroundStyle(Palette.onInk)
                    .frame(width: track, alignment: .leading)
                    .mask(alignment: .leading) { Capsule().frame(width: fillWidth) }
                if showsControls { HStack {
                    Spacer()
                    Button {
                        model.togglePause()
                    } label: {
                        Image(systemName: paused ? "play.fill" : "pause.fill")
                            .font(.system(size: height * 0.24, weight: .semibold))
                            .frame(width: height * 0.6, height: height * 0.6)
                            .background(Circle().fill(Color.primary.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(paused ? "Resume uploads" : "Pause uploads")
                    .accessibilityLabel(paused ? "Resume uploads" : "Pause uploads")
                }
                .padding(.trailing, (height - height * 0.6) / 2) }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.9), value: fraction)
        .animation(.easeOut(duration: 0.2), value: paused)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(Int(fraction * 100)) percent uploaded")
    }

    private var label: some View {
        HStack(spacing: 8) {
            Text("\(Int((fraction * 100).rounded()))%")
                .font(.system(size: height * 0.3, weight: .bold, design: .rounded))
                .monospacedDigit()
                .numericTransition()
            Text(model.status.paused ? "Paused" : "Uploading")
                .font(.system(size: height * 0.23, weight: .semibold))
            Spacer(minLength: 8)
            Text(fileLine)
                .font(.system(size: height * 0.22, design: .monospaced))
                .opacity(0.85)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, height * 0.36)
        .padding(.trailing, height * 0.3)
    }
}

/// Small bubbles drifting off the fill's edge. Paused with Reduce Motion.
private struct Fizz: View {
    var active: Bool
    var height: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { ctx in
            Canvas { gc, size in
                guard active else { return }
                let t = ctx.date.timeIntervalSinceReferenceDate
                for i in 0..<14 {
                    let seed = Double(i) * 12.9898
                    let speed = 0.35 + (sin(seed) + 1) * 0.25
                    let life = (t * speed + Double(i) / 14).truncatingRemainder(dividingBy: 1)
                    // Born near the edge (x ≈ 52), drifting back into the fill.
                    let x = 52 + 8 * sin(seed * 3) - life * 40
                    let y = size.height / 2 + sin(t * 1.7 + seed) * size.height * 0.28 * (0.4 + life)
                    let r = (1.2 + (cos(seed) + 1) * 1.3) * (1 - life * 0.5)
                    let alpha = sin(life * .pi) * 0.45
                    let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    gc.fill(Path(ellipseIn: rect), with: .color(Palette.onInk.opacity(alpha)))
                }
            }
        }
    }
}

/// Darker diagonal hairlines across the upload fill.
private struct Hairlines: View {
    var body: some View {
        Canvas { gc, size in
            var p = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 7
            }
            gc.stroke(p, with: .color(Palette.onInk.opacity(0.1)), lineWidth: 0.75)
        }
    }
}

/// Upload progress for the popover and the Files view: the pill, then
/// bytes and time left when it's a real transfer.
struct UploadSection: View {
    @EnvironmentObject var model: AppModel
    var height: CGFloat = 56

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            UploadPill(height: height)
            UploadCaption()
                .padding(.horizontal, 8)
        }
    }
}

/// "1.2 GB of 2 GB" on the left and the time left on the right. Bytes only
/// for real transfers: with many small files the total is tiny and jumps.
struct UploadCaption: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.status
        if s.uploadBytes >= 1 << 20 {
            HStack {
                Text("\(Fmt.bytes(s.uploadDone)) of \(Fmt.bytes(s.uploadBytes))")
                Spacer()
                if let left = timeLeft { Text(left) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }

    private var timeLeft: String? {
        let s = model.status
        let left = s.uploadBytes - s.uploadDone
        guard !s.paused, model.uploadRate > 1, left > 0 else { return nil }
        return "about \(Fmt.duration(Double(left) / model.uploadRate)) left"
    }
}

/// The Overview's upload card: a heading with the speed, a pause button,
/// the pill and the caption.
struct UploadCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.status
        let n = max(s.uploadList.count, s.pendingUploads)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(s.paused ? "Paused" : "Uploading \(n == 1 ? "1 file" : "\(n) files")")
                    .font(.headline)
                    .numericTransition()
                if !s.paused && model.uploadRate > 1 {
                    Text("· \(Fmt.bytes(Int64(model.uploadRate)))/s")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Button {
                    model.togglePause()
                } label: {
                    Image(systemName: s.paused ? "play.fill" : "pause.fill")
                        .frame(width: 14, height: 14)
                }
                .glassButton(circle: true)
                .help(s.paused ? "Resume uploads" : "Pause uploads")
                .accessibilityLabel(s.paused ? "Resume uploads" : "Pause uploads")
            }
            UploadPill(height: 50, showsControls: false)
            UploadCaption()
        }
        .padding(18)
        .liquidGlassSurface(cornerRadius: 22)
    }
}

// MARK: - Drop card

/// A big glass card with a folder and an up arrow. Drop files on it, or
/// click it to choose files. Files go into `folder` ("" is the top).
/// `wide` lays it out sideways with buttons, for the Overview.
struct FolderDropCard: View {
    @EnvironmentObject var model: AppModel
    var compact = false
    var wide = false
    var folder: String = ""
    @State private var targeted = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var enabled: Bool { model.status.connected && model.phase == .ready }

    var body: some View {
        Group {
            if wide {
                wideLayout
            } else {
                Button {
                    pickFilesToUpload(model: model, into: folder)
                } label: {
                    tallLayout
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(!enabled)
        .liquidGlassSurface(cornerRadius: 22, tint: targeted ? Palette.ink.opacity(0.18) : nil, interactive: !wide)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Palette.ink.opacity(targeted ? 0.7 : 0), lineWidth: 2)
                .allowsHitTesting(false)
        )
        .scaleEffect(targeted && !reduceMotion ? 1.015 : 1)
        .animation(Motion.spring(reduceMotion), value: targeted)
        .animation(Motion.hover(reduceMotion), value: hovering)
        .onHover { hovering = $0 && enabled }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            guard enabled else { return false }
            model.handleDrop(providers: providers, into: folder)
            return true
        }
    }

    private var tallLayout: some View {
        VStack(spacing: compact ? 8 : 12) {
            UploadFolderGlyph(size: compact ? 50 : 72, lifted: targeted || hovering)
            VStack(spacing: 2) {
                Text(targeted ? "Drop to add to Lockling" : "Drag & drop files here")
                    .font(compact ? .callout.weight(.semibold) : .headline)
                    .contentTransition(.opacity)
                Text("or click to choose")
                    .font(compact ? .caption : .callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 14 : 22)
        .padding(.horizontal, 12)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .help("Add files to Lockling. They're encrypted on this Mac first.")
    }

    private var wideLayout: some View {
        HStack(spacing: 22) {
            UploadFolderGlyph(size: 64, lifted: targeted || hovering)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 6) {
                Text(targeted ? "Drop to add to Lockling" : "Drop files to upload")
                    .font(.title3.weight(.semibold))
                    .contentTransition(.opacity)
                Text("They're encrypted on this Mac before anything leaves it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        pickFilesToUpload(model: model, into: folder)
                    } label: {
                        Label("Choose Files…", systemImage: "arrow.up")
                    }
                    .glassButton(prominent: true)
                    if model.finder.state == .on {
                        Button("Open in Finder") { model.openDrive() }
                            .glassButton()
                    }
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A neutral folder with a sheet of paper and an up arrow on its frosted
/// front.
struct UploadFolderGlyph: View {
    var size: CGFloat
    var lifted = false

    var body: some View {
        let w = size * 1.25
        let h = size
        ZStack(alignment: .bottom) {
            FolderTabShape()
                .fill(Palette.ink.opacity(0.8))
                .frame(width: w, height: h * 0.86)
                .frame(maxHeight: .infinity, alignment: .top)
            RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                .fill(Palette.light)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.1), lineWidth: 0.75)
                )
                .frame(width: w * 0.7, height: h * 0.5)
                .offset(y: lifted ? -h * 0.3 : -h * 0.22)
            front
                .frame(width: w, height: h * 0.66)
                .overlay {
                    Image(systemName: "arrow.up")
                        .font(.system(size: size * 0.28, weight: .bold))
                        .foregroundStyle(Palette.onInk)
                        .offset(y: lifted ? -2 : 0)
                }
        }
        .frame(width: w, height: h)
        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var front: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
        let wash = LinearGradient(colors: [Palette.ink.opacity(0.75), Palette.ink.opacity(0.45)],
                                  startPoint: .top, endPoint: .bottom)
        let rim = shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08)],
                                                    startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
        if #available(macOS 26.0, *) {
            shape.fill(wash).glassEffect(.regular, in: shape).overlay(rim)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.fill(wash)).overlay(rim)
        }
    }
}

/// The back of a folder: a body with a tab on the top left.
struct FolderTabShape: Shape {
    var tabHeightRatio: CGFloat = 0.16
    var cornerRatio: CGFloat = 0.14

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) * cornerRatio
        let tabW = min(rect.width * 0.42, 130)
        let tabH = rect.height * tabHeightRatio
        var p = Path()
        p.move(to: CGPoint(x: 0, y: r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: .zero)
        p.addLine(to: CGPoint(x: tabW - tabH * 0.6, y: 0))
        p.addCurve(to: CGPoint(x: tabW + tabH * 0.6, y: tabH),
                   control1: CGPoint(x: tabW, y: 0), control2: CGPoint(x: tabW, y: tabH))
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
