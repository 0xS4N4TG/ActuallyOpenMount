import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject var model: AppModel
    var openSearch: () -> Void = {}

    var body: some View {
        Group {
            if model.phase == .ready {
                HStack(spacing: 0) {
                    SidebarView(openSearch: openSearch)
                    Rectangle()
                        .fill(Theme.border)
                        .frame(width: 1)
                        .ignoresSafeArea()
                    contentStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.canvas)
                }
            } else {
                OnboardingView()
                    .background(Theme.canvas)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }

    @ViewBuilder
    private var contentStage: some View {
        switch model.tab {
        case .drive:
            DriveTab(openSearch: openSearch)
        case .files:
            FilesTab()
        case .offline:
            OfflineTab()
        case .deleted:
            DeletedTab()
        case .settings:
            SettingsTab()
        }
    }
}

// MARK: - Sidebar

private struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    var openSearch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top brand bar (clears macOS traffic lights)
            HStack(spacing: 9) {
                AppLogo(size: 24)
                Text("Sealdrive")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Circle()
                    .fill(statusDot)
                    .frame(width: 7, height: 7)
                    .help(model.status.connected ? "Connected" : "Not connected")
            }
            .padding(.top, 34)
            .padding(.horizontal, 14)

            // Quick search trigger
            Button(action: openSearch) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text("Search files…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.50))
                    Spacer()
                    Text("⌃⌥O")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .liquidGlassSurface(cornerRadius: 10, interactive: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)

            // Favorites / Navigation
            VStack(alignment: .leading, spacing: 3) {
                Text("FAVORITES")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Color.white.opacity(0.36))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)

                navRow(.drive, title: "Overview", icon: "square.grid.2x2.fill")
                navRow(.files, title: "Sealdrive", icon: "externaldrive.fill", trailing: model.itemCount.map { "\($0)" })
                navRow(.offline, title: "Offline Folders", icon: "arrow.down.circle.fill")
                navRow(.deleted, title: "Recently Deleted", icon: "trash.fill")
                navRow(.settings, title: "Settings", icon: "gearshape.fill")
            }
            .padding(.horizontal, 10)

            Spacer()

            // Bottom drive & Mac space glass card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    OnMacPill(bytes: model.finder.onMacBytes, lightSurface: false)
                    Spacer()
                }
                if model.status.connected && model.finder.state == .on {
                    Button {
                        model.openDrive()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11.5))
                            Text("Open in Finder")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.55))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(cornerRadius: 10, tint: Theme.accent, interactive: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        Task {
                            if model.status.connected { await model.addToFinder() } else { await model.connect() }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill").font(.system(size: 11))
                            Text(model.status.connected ? "Enable in Finder" : "Connect Drive")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.working)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .frame(width: 218)
        .background(Theme.sidebar)
    }

    private var statusDot: Color {
        guard model.status.connected else { return Color.white.opacity(0.3) }
        if model.status.paused { return Theme.warn }
        if model.status.isUploading { return Theme.accent }
        return Theme.green
    }

    private func navRow(_ tab: WindowTab, title: String, icon: String, trailing: String? = nil) -> some View {
        let active = model.tab == tab
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                if tab == .files { model.browsePath = "" }
                model.tab = tab
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(active ? .white : Color.white.opacity(0.55))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? .white : Color.white.opacity(0.76))
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(active ? .white.opacity(0.85) : Color.white.opacity(0.42))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(active ? Color.white.opacity(0.18) : Color.white.opacity(0.07)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? Theme.accent : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Drive Overview (Bento #1F1F1F + #F3F5F7 + OpenMount Flow)

struct DriveTab: View {
    @EnvironmentObject var model: AppModel
    var openSearch: () -> Void = {}
    @State private var cryptoMode: CryptoViewMode = .yourMac

    enum CryptoViewMode: String, CaseIterable {
        case yourMac = "Your Mac"
        case server = "Server"
    }

    private var topFolders: [FileItem] {
        model.rootItems.filter(\.isDir).prefix(4).map { $0 }
    }

    private var topFiles: [FileItem] {
        model.rootItems.filter { !$0.isDir }.prefix(5).map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                heroStorageCard
                if model.integrityAlarm { IntegrityWarning() }
                if model.status.isUploading { UploadPanel() }

                // Image 9 inspired Widgets + Storage Analytics Bento Row
                widgetsBentoSection

                // Image 6 inspired Tactile Folders + #F3F5F7 File Cards Bento Grid
                spacesAndFilesBento

                ErrorLine(text: model.messageKind == "tampered" ? nil : (model.message ?? model.status.lastError))
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 28)
        }
        .background(Theme.canvas)
    }

    private var topBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                Text(model.status.connected ? model.driveSummary : "Connect to mount your encrypted drive in Finder.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    GlassPillButton(title: "Drop File", icon: "plus", prominent: false) {
                        pickFilesToUpload(model: model)
                    }
                    if model.status.connected && model.finder.state == .on {
                        GlassPillButton(title: "Open in Finder", icon: "folder.fill", prominent: true) {
                            model.openDrive()
                        }
                    } else if model.status.connected {
                        GlassPillButton(title: "Turn On in Finder", icon: "switch.2", prominent: true) {
                            Task { await model.addToFinder() }
                        }
                    } else {
                        GlassPillButton(title: "Connect", icon: "bolt.fill", prominent: true) {
                            Task { await model.connect() }
                        }
                    }
                }
            }
        }
    }

    private var greeting: String {
        if let name = model.account?.name, !name.isEmpty {
            let first = name.split(separator: " ").first.map(String.init) ?? name
            return "Hello, \(first)"
        }
        return "Sealdrive"
    }

    // Crisp #F3F5F7 hero bento card (Image 9 + OpenMount status)
    private var heroStorageCard: some View {
        let s = model.status
        let a = model.account
        let ratio: Double = {
            guard let a, a.limitBytes > 0 else { return 0 }
            return min(1, Double(a.usageBytes) / Double(a.limitBytes))
        }()

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                        .frame(width: 50, height: 50)
                    Image(systemName: "externaldrive.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Sealdrive")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Theme.inkDark)
                        if s.connected && model.finder.state == .on {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                Text("In Finder")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(Theme.greenInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Theme.green.opacity(0.16)))
                        }
                    }
                    if let email = a?.email, !email.isEmpty {
                        Text("Google Drive · \(email)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.inkMuted)
                    } else {
                        Text("Encrypted drive backed by your Google Drive")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.inkMuted)
                    }
                }

                Spacer()

                OnMacPill(bytes: model.finder.onMacBytes, lightSurface: true)
            }

            // Quick action icon buttons (Image 9 style)
            HStack(spacing: 10) {
                heroActionCircle(icon: "folder.fill", label: "Browse") {
                    model.browsePath = ""
                    model.tab = .files
                }
                heroActionCircle(icon: "arrow.down.circle.fill", label: "Offline") {
                    model.tab = .offline
                }
                heroActionCircle(icon: "sparkles", label: "Free Space") {
                    Task { await model.freeUpSpace() }
                }
                heroActionCircle(icon: "magnifyingglass", label: "Search", action: openSearch)
                Spacer()
                if let a {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Fmt.bytes(a.usageBytes))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.inkDark)
                        if a.limitBytes > 0 {
                            Text("of \(Fmt.bytes(a.limitBytes)) used")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.inkMuted)
                        }
                    }
                }
            }

            // Storage progress bar
            if let a, a.limitBytes > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.black.opacity(0.08))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Theme.accent, Color(red: 0.34, green: 0.44, blue: 0.98)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, geo.size.width * ratio))
                    }
                }
                .frame(height: 7)
            }
        }
        .padding(18)
        .lightBentoCard(cornerRadius: 20)
    }

    private func heroActionCircle(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(Theme.inkDark)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.black.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // OpenMount "End-to-end encrypted" interactive card (Your Mac vs Server)
    private var encryptionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Theme.greenSoft)
                            .frame(width: 32, height: 32)
                        Image(systemName: cryptoMode == .yourMac ? "lock.open.fill" : "lock.shield.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(cryptoMode == .yourMac ? Theme.green : Theme.accent)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(cryptoMode == .yourMac ? "Unlocked on this Mac" : "Scrambled in Google Drive")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(cryptoMode == .yourMac ? "Master key stays in Keychain" : "AES-256 names & encrypted chunks")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.52))
                    }
                }
                Spacer()
                // Segmented pill toggle
                HStack(spacing: 2) {
                    ForEach(CryptoViewMode.allCases, id: \.self) { mode in
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { cryptoMode = mode }
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .foregroundStyle(cryptoMode == mode ? Theme.inkDark : Color.white.opacity(0.65))
                                .background(
                                    Capsule().fill(cryptoMode == mode ? Theme.lightCard : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            }

            VStack(spacing: 6) {
                let sample = Array(model.rootItems.prefix(3))
                if sample.isEmpty {
                    cryptoPreviewRow(
                        name: cryptoMode == .yourMac ? "No files yet" : "—",
                        size: "0 B",
                        isScrambled: cryptoMode == .server
                    )
                } else {
                    ForEach(sample) { item in
                        cryptoPreviewRow(
                            name: cryptoMode == .yourMac ? item.name : scrambledName(for: item.name),
                            size: item.isDir ? "Folder" : Fmt.bytes(item.size),
                            isScrambled: cryptoMode == .server
                        )
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .darkBentoCard(cornerRadius: 18)
    }

    private func cryptoPreviewRow(name: String, size: String, isScrambled: Bool) -> some View {
        HStack {
            Text(name)
                .font(isScrambled ? .system(size: 11.5, weight: .medium, design: .monospaced) : .system(size: 12, weight: .medium))
                .foregroundStyle(isScrambled ? Theme.accent.opacity(0.9) : Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(size)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.45))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }

    private func scrambledName(for name: String) -> String {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz0123456789")
        var h: UInt64 = 14695981039346656037
        for b in name.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        var out = ""
        for _ in 0..<22 {
            out.append(alphabet[Int(h % UInt64(alphabet.count))])
            h = (h >> 5) ^ (h &* 2654435761)
        }
        return out + ".enc"
    }

    private var dropAndLockCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Quick Drop")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    pickFilesToUpload(model: model)
                } label: {
                    Label("Choose…", systemImage: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            DropZone()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .darkBentoCard(cornerRadius: 18)
    }

    // MARK: Widgets + Storage Analytics Bento (Image 9 inspired)

    private var widgetsBentoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Widgets")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)

            HStack(alignment: .top, spacing: 12) {
                // Left vertical dark widget rail (Image 9: Offline / Free Space / Safebox)
                VStack(spacing: 10) {
                    widgetRailRow(icon: "arrow.down.circle.fill", title: "Offline") {
                        model.tab = .offline
                    }
                    widgetRailRow(icon: "sparkles", title: "Clean up") {
                        Task { await model.freeUpSpace() }
                    }
                    widgetRailRow(icon: "lock.shield.fill", title: "Safebox") {
                        model.tab = .settings
                    }
                }
                .padding(12)
                .frame(width: 126)
                .darkBentoCard(cornerRadius: 18)

                // Middle stacked: End-to-End Encrypted + Quick Drop
                VStack(spacing: 12) {
                    encryptionCard
                    dropAndLockCard
                }
                .frame(maxWidth: .infinity)

                // Right #F3F5F7 Storage Analytics Bar Chart Card (Image 9 exact aesthetic)
                storageChartCard
                    .frame(width: 224)
            }
        }
    }

    private func widgetRailRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var storageChartCard: some View {
        let buckets = computeStorageBuckets()
        let maxVal = max(buckets.map(\.bytes).max() ?? 1, 1)
        let peakIdx = buckets.enumerated().max(by: { $0.element.bytes < $1.element.bytes })?.offset ?? 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.black.opacity(0.07))
                        .frame(width: 30, height: 30)
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkDark)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Info")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(red: 0.36, green: 0.42, blue: 0.96)))
                    Text("Track storage")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.inkDark)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(buckets.enumerated()), id: \.offset) { idx, b in
                    let frac = max(0.16, Double(b.bytes) / Double(maxVal))
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(idx == peakIdx ? Color(red: 0.36, green: 0.42, blue: 0.96) : Theme.canvas)
                            .frame(height: 82 * frac)
                            .help("\(b.label): \(Fmt.bytes(b.bytes))")
                        Text(b.label)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 100, alignment: .bottom)
        }
        .padding(14)
        .lightBentoCard(cornerRadius: 20)
    }

    private func computeStorageBuckets() -> [(label: String, bytes: Int64)] {
        var docs: Int64 = 0
        var media: Int64 = 0
        var photos: Int64 = 0
        var other: Int64 = 0
        for item in model.rootItems where !item.isDir {
            let ext = (item.name as NSString).pathExtension.lowercased()
            switch ext {
            case "pdf", "txt", "md", "doc", "docx", "ppt", "pptx", "key", "xls", "xlsx":
                docs += max(item.size, 1024)
            case "mp4", "mov", "mkv", "avi", "m4v", "webm", "mp3", "wav":
                media += max(item.size, 1024)
            case "jpg", "jpeg", "png", "heic", "gif", "webp":
                photos += max(item.size, 1024)
            default:
                other += max(item.size, 1024)
            }
        }
        let onMac = model.finder.onMacBytes
        return [
            ("Docs", docs),
            ("Media", media),
            ("Photos", photos),
            ("Mac", onMac),
            ("Other", other)
        ]
    }

    // MARK: Tactile Folders & File Bento Grid (Image 6 inspired)

    private var spacesAndFilesBento: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Spaces & Files")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button("Open full browser") {
                    model.browsePath = ""
                    model.tab = .files
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            }

            // Tactile colored folder row (real folders + smart spaces so they're always functional)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 215), spacing: 12)], spacing: 12) {
                if topFolders.isEmpty {
                    TactileFolderCard(
                        name: "All Files",
                        subtitle: Fmt.items(model.itemCount ?? 0),
                        isOffline: false,
                        compact: true
                    ) {
                        model.browsePath = ""
                        model.tab = .files
                    }
                    .onTapGesture {
                        model.browsePath = ""
                        model.tab = .files
                    }

                    TactileFolderCard(
                        name: "Offline",
                        subtitle: "Kept on Mac",
                        isOffline: true,
                        compact: true
                    ) {
                        model.tab = .offline
                    }
                    .onTapGesture { model.tab = .offline }

                    TactileFolderCard(
                        name: "Trash",
                        subtitle: "30-day undo",
                        isOffline: false,
                        compact: true
                    ) {
                        model.tab = .deleted
                    }
                    .onTapGesture { model.tab = .deleted }
                } else {
                    ForEach(topFolders) { folder in
                        TactileFolderCard(
                            name: folder.name,
                            subtitle: (folder.offline ?? false) ? "Kept on Mac" : "Streamed · 0 B",
                            isOffline: folder.offline ?? false,
                            compact: true
                        ) {
                            model.navigateToFolder(folder.path)
                        }
                        .onTapGesture {
                            model.navigateToFolder(folder.path)
                        }
                    }
                }
            }

            if !topFiles.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 205, maximum: 280), spacing: 12)], spacing: 12) {
                    ForEach(topFiles) { item in
                        FileBentoCard(item: item, isSelected: false) {
                            model.open(item.path)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Integrity warning

/// Shown when files in Google Drive don't match Sealdrive's signed list:
/// swapped for another file, rolled back to an older version, deleted, or
/// added from outside. Sealdrive refuses to open those files.
struct IntegrityWarning: View {
    @EnvironmentObject var model: AppModel
    @State private var confirming = false

    private var problems: [IntegrityProblem] { model.status.integrity?.problemList ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Some files in Google Drive were changed outside Sealdrive",
                  systemImage: "exclamationmark.shield.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.warn)
            Text(model.messageKind == "tampered"
                 ? "Sealdrive's signed list of your files was changed or replaced with an older one, so Sealdrive stays disconnected. This can mean someone with access to your Google account tampered with it."
                 : "Sealdrive won't open these files, because they don't match what this Mac last saved. Someone may have swapped them or put back an older version.")
                .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.70))
                .fixedSize(horizontal: false, vertical: true)
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(problems.prefix(8), id: \.self) { p in
                        HStack(spacing: 6) {
                            Text(p.name).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(label(p.kind)).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.55))
                        }
                    }
                    if problems.count > 8 {
                        Text("and \(problems.count - 8) more").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.55))
                    }
                }
            }
            HStack {
                Text("If you changed these yourself, for example by restoring an old version in Google Drive, you can keep them.")
                    .font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Trust Current Files…") { confirming = true }.disabled(model.working)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.warn.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.warn.opacity(0.35)))
        .confirmationDialog("Trust the files in Google Drive as they are now?", isPresented: $confirming) {
            Button("Trust Current Files", role: .destructive) { Task { await model.trustCurrentFiles() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sealdrive will disconnect, sign a new list from what is in Google Drive now, and connect again. Only do this if you know why the files changed.")
        }
    }

    private func label(_ kind: String) -> String {
        switch kind {
        case "changed": return "changed"
        case "missing": return "missing"
        case "unknown": return "added outside Sealdrive"
        default: return kind
        }
    }
}

// MARK: - Offline

struct OfflineTab: View {
    @EnvironmentObject var model: AppModel
    @State private var rows: [FileItem] = []
    @State private var pinned: Set<String> = []
    @State private var saving: Set<String> = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Offline folders")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Keep chosen folders fully downloaded for flights and slow Wi-Fi. Everything else stays online.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                Spacer()
                Text("\(pinned.count) offline")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(tint: Theme.green)
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 16)

            Divider().overlay(Theme.border)

            if !model.status.connected {
                notConnected
            } else if rows.isEmpty && !loading {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 28))
                        .foregroundStyle(Color.white.opacity(0.35))
                    Text("No folders or files in Sealdrive yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(rows) { item in
                            OfflineRow(
                                item: item,
                                keep: pinned.contains(item.path),
                                isSaving: saving.contains(item.path)
                            ) { keep in
                                Task { await toggle(item, keep) }
                            }
                        }
                    }
                    .padding(24)
                }
            }
            ErrorLine(text: error).padding(.horizontal, 24).padding(.bottom, 12)
        }
        .background(Theme.canvas)
        .task(id: model.status.connected) { await load() }
    }

    private var notConnected: some View {
        VStack(spacing: 12) {
            Text("Connect the drive to choose offline folders.")
                .foregroundStyle(Color.white.opacity(0.6))
            GlassPillButton(title: "Connect", icon: "bolt.fill", prominent: true) {
                Task { await model.connect() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        guard model.status.connected else { return }
        loading = true
        defer { loading = false }
        do {
            let p = try await model.offline()
            pinned = Set(p)
            var items = try await model.list("")
            let top = Set(items.map(\.path))
            for path in p where !top.contains(path) {
                items.append(FileItem(name: (path as NSString).lastPathComponent, path: path, isDir: true, size: 0,
                                      modified: nil, onMac: nil, offline: true))
            }
            rows = items
            error = nil
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func toggle(_ item: FileItem, _ keep: Bool) async {
        saving.insert(item.path)
        defer { saving.remove(item.path) }
        do {
            try await model.setOffline(item.path, keep: keep)
            if keep { pinned.insert(item.path) } else { pinned.remove(item.path) }
            error = nil
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}

struct OfflineRow: View {
    var item: FileItem
    var keep: Bool
    var isSaving: Bool = false
    var onChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(item.isDir ? Theme.folderColors(for: item.name).front.opacity(0.20) : Color.white.opacity(0.08))
                    .frame(width: 40, height: 40)
                Image(systemName: fileIcon(item.name, isDir: item.isDir))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(item.isDir ? Theme.folderColors(for: item.name).top : Theme.lightCard)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    if !item.isDir && item.size > 0 {
                        Text(Fmt.bytes(item.size))
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                }
                Text(isSaving
                     ? "Downloading to Mac…"
                     : (keep ? "Kept on this Mac" : "Available online · \(Fmt.bytes(item.onMac ?? 0)) on Mac"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            Spacer()
            if isSaving {
                Badge(text: "Saving…", filled: true, tone: .accent)
            } else if keep {
                Badge(text: "Offline", filled: true, tone: .green, icon: "checkmark")
            } else {
                Badge(text: "Online", filled: false)
            }
            Toggle("", isOn: Binding(get: { keep }, set: { onChange($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .disabled(isSaving)
                .help(keep ? "Stop keeping on this Mac" : "Keep on this Mac")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .darkBentoCard(cornerRadius: 14)
    }
}

// MARK: - Recently Deleted

struct DeletedTab: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [DeletedItem] = []
    @State private var restoredIDs: Set<String> = []
    @State private var error: String?
    @State private var loading = false
    @State private var confirmForever: DeletedItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Recently Deleted")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Deleted files stay for 30 days, so mistakes are easy to undo.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                GlassPillButton(title: "Refresh", icon: "arrow.clockwise") {
                    Task { await load() }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 16)

            Divider().overlay(Theme.border)

            if items.isEmpty && !loading {
                VStack(spacing: 10) {
                    Image(systemName: "trash.slash")
                        .font(.system(size: 28))
                        .foregroundStyle(Color.white.opacity(0.32))
                    Text(model.status.connected ? "Nothing deleted in the last 30 days." : "Connect the drive to see deleted files.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(items) { item in
                            let wasRestored = restoredIDs.contains(item.id)
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(wasRestored ? Theme.greenSoft : Color.white.opacity(0.08))
                                        .frame(width: 38, height: 38)
                                    Image(systemName: fileIcon(item.name, isDir: item.isDir))
                                        .font(.system(size: 16))
                                        .foregroundStyle(wasRestored ? Theme.green : Color.white.opacity(0.75))
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text(wasRestored
                                         ? "Restored to Drive"
                                         : "Deleted \(Fmt.relative(item.deletedAt)) · gone \(Fmt.relative(item.expiresAt))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(wasRestored ? Theme.green : Color.white.opacity(0.52))
                                }
                                Spacer()
                                if wasRestored {
                                    Badge(text: "Restored", filled: true, tone: .green, icon: "checkmark")
                                } else {
                                    GlassPillButton(title: "Restore", icon: "arrow.uturn.backward") {
                                        Task { await restore(item) }
                                    }
                                    Menu {
                                        Button("Delete Forever…", role: .destructive) { confirmForever = item }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(0.65))
                                            .frame(width: 28, height: 28)
                                            .background(Circle().fill(Color.white.opacity(0.06)))
                                    }
                                    .menuStyle(.borderlessButton)
                                    .menuIndicator(.hidden)
                                    .fixedSize()
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .darkBentoCard(cornerRadius: 14)
                        }
                    }
                    .padding(24)
                }
            }
            ErrorLine(text: error).padding(.horizontal, 24).padding(.bottom, 12)
        }
        .background(Theme.canvas)
        .task(id: model.status.connected) { await load() }
        .alert("Delete “\(confirmForever?.name ?? "")” now?", isPresented: Binding(
            get: { confirmForever != nil }, set: { if !$0 { confirmForever = nil } })) {
            Button("Delete Now", role: .destructive) {
                if let item = confirmForever { Task { await forever(item) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It can't be brought back after this.")
        }
    }

    private func load() async {
        guard model.status.connected else { items = []; return }
        loading = true
        defer { loading = false }
        do { items = try await model.trash(); error = nil } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func restore(_ item: DeletedItem) async {
        do {
            try await model.restoreDeleted(item.id)
            withAnimation(.easeOut(duration: 0.2)) { _ = restoredIDs.insert(item.id) }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation(.easeOut(duration: 0.25)) {
                items.removeAll { $0.id == item.id }
                restoredIDs.remove(item.id)
            }
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }

    private func forever(_ item: DeletedItem) async {
        do { try await model.deleteForever(item.id); items.removeAll { $0.id == item.id } } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}
