import AppKit
import SwiftUI

/// Names of the Darwin notifications the Finder extension posts after
/// Copy Lockling Link. They carry no data, so the app asks the engine
/// for the newest share when one arrives. (Keep in step with
/// FileProviderExtension.swift.)
enum ShareSignal {
    static let made = "io.github.0xs4n4tg.sealdrive.share.made"
    static let failed = "io.github.0xs4n4tg.sealdrive.share.failed"
    static let failedLinkService = "io.github.0xs4n4tg.sealdrive.share.failed.linkService"
}

/// One share link, as the engine's /shares lists it.
struct ShareLink: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var url: String
    var created: Date
    var expires: Date
    var state: String
    var error: String?
    var dir: Bool?

    var isPreparing: Bool { state == "preparing" }
    var isFailed: Bool { state == "failed" }
    var isLive: Bool { expires > Date() }

    /// "Expires in 7 days", "Expires in 5 hours".
    var expiryText: String {
        let left = expires.timeIntervalSinceNow
        if left <= 0 { return "Expired" }
        func unit(_ n: Int, _ word: String) -> String { "Expires in \(n) \(word)\(n == 1 ? "" : "s")" }
        if left >= 86400 * 0.95 { return unit(max(1, Int((left / 86400).rounded())), "day") }
        if left >= 3600 { return unit(Int((left / 3600).rounded()), "hour") }
        return unit(max(1, Int((left / 60).rounded())), "minute")
    }
}

/// The newest share links, for the popover's "Recent links" and the HUD.
@MainActor
final class ShareLinks: ObservableObject {
    static let shared = ShareLinks()
    @Published private(set) var recent: [ShareLink] = []
    /// Set when a Copy Lockling Link just finished; the HUD listens.
    var onEvent: ((ShareHUD.Kind) -> Void)?
    private var observing = false

    func refresh(model: AppModel) async {
        guard model.status.connected else { recent = []; return }
        guard let all: [ShareLink] = try? await model.engine.list("/shares") else { return }
        recent = Array(all.filter { $0.isLive && !$0.isFailed }.prefix(3))
    }

    func revoke(_ link: ShareLink, model: AppModel) async {
        let _: Empty? = try? await model.engine.post("/share/revoke", ["id": link.id])
        recent.removeAll { $0.id == link.id }
        await refresh(model: model)
    }

    func copy(_ link: ShareLink) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(link.url, forType: .string)
    }

    // MARK: Darwin notifications from the extension

    func startObserving(model: AppModel) {
        guard !observing else { return }
        observing = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let names = [ShareSignal.made, ShareSignal.failed, ShareSignal.failedLinkService]
        for n in names {
            CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
                guard let raw = name.map({ $0.rawValue as String }) else { return }
                Task { @MainActor in ShareLinks.shared.signal(raw) }
            }, n as CFString, nil, .deliverImmediately)
        }
        self.model = model
    }

    private weak var model: AppModel?

    private func signal(_ name: String) {
        switch name {
        case ShareSignal.made:
            guard let model else { return }
            Task {
                await refresh(model: model)
                // The extension puts the URL on the clipboard; do it here
                // too, in case a sandboxed extension's write is dropped.
                if let newest = recent.first, newest.created.timeIntervalSinceNow > -30 {
                    copy(newest)
                    onEvent?(.copied(newest))
                } else {
                    onEvent?(.failed("Couldn't find the new link."))
                }
            }
        case ShareSignal.failedLinkService:
            onEvent?(.failed("Couldn't reach the Lockling link service. Check your connection and try again."))
        default:
            onEvent?(.failed("Couldn't make the link. Try again in a moment."))
        }
    }
}

// MARK: - HUD

enum ShareHUD {
    enum Kind: Equatable {
        case copied(ShareLink)
        case failed(String)
    }
}

/// A small card under the menu bar icon. It never takes focus; a click
/// opens the popover.
@MainActor
final class ShareHUDPanel: NSPanel {
    private var hideTask: Task<Void, Never>?
    var onClick: () -> Void = {}

    /// The card is 300 wide; the rest is room for its shadow.
    static let width: CGFloat = 328
    static let margin: CGFloat = 14

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 74 + 2 * Self.margin),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // the card draws its own soft shadow
        level = .statusBar
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows `kind` under `anchor` (the status item's frame, in screen
    /// coordinates) for about 2.5 seconds.
    func present(_ kind: ShareHUD.Kind, under anchor: NSRect) {
        let host = NSHostingView(rootView: ShareHUDView(kind: kind) { [weak self] in self?.onClick() })
        let fit = host.fittingSize
        let size = NSSize(width: Self.width, height: max(74 + 2 * Self.margin, fit.height))
        contentView = host
        setContentSize(size)
        var x = anchor.midX - size.width / 2
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main {
            x = min(max(screen.visibleFrame.minX + 8, x), screen.visibleFrame.maxX - size.width - 8)
        }
        let finalY = anchor.minY - size.height - 6 + Self.margin
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        hideTask?.cancel()
        if !isVisible {
            alphaValue = 0
            setFrameOrigin(NSPoint(x: x, y: finalY + (reduce ? 0 : 6)))
            orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            animator().setFrameOrigin(NSPoint(x: x, y: finalY))
        }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        hideTask?.cancel()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                if self?.alphaValue == 0 { self?.orderOut(nil) }
            }
        })
    }
}

struct ShareHUDView: View {
    var kind: ShareHUD.Kind
    var onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            HStack(spacing: 12) {
                AppLogo(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    switch kind {
                    case .copied(let link):
                        Text("Link copied").font(.system(size: 13.5, weight: .semibold))
                        Text(link.name)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(link.isPreparing ? "Preparing… · " + link.expiryText : link.expiryText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    case .failed(let message):
                        Text("Couldn't make the link").font(.system(size: 13.5, weight: .semibold))
                        Text(message)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: ShareHUDPanel.width - 2 * ShareHUDPanel.margin, alignment: .leading)
            .cleanCard(radius: 14)
            .padding(ShareHUDPanel.margin) // room for the shadow
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Recent links in the popover

struct RecentLinksSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var links = ShareLinks.shared

    var body: some View {
        if !links.recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Recent links")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                ForEach(Array(links.recent.enumerated()), id: \.element.id) { i, link in
                    if i > 0 { Hairline() }
                    row(link)
                }
            }
        }
    }

    private func row(_ link: ShareLink) -> some View {
        HStack(spacing: 10) {
            Image(systemName: link.dir == true ? "folder" : "link")
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(link.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(link.isPreparing ? "Preparing…" : link.expiryText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            iconButton("doc.on.doc", "Copy link") { links.copy(link) }
            iconButton("xmark", "Stop sharing") { Task { await links.revoke(link, model: model) } }
        }
        .padding(.vertical, 6)
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }
}
