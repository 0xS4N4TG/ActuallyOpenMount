import AppKit
import Combine
import Sparkle

/// Sparkle's standard update flow: a daily check against the appcast on
/// actuallyopenmount.space, and the usual "A new version of Lockling is
/// available" window with release notes. Updates are verified with the
/// EdDSA key in Info.plist (SUPublicEDKey) before anything is installed.
@MainActor
final class Updates: NSObject, ObservableObject {
    static let shared = Updates()

    /// Nil when the build has no update key (a local build without
    /// config/sparkle.env): no checks, and the menu items stay disabled.
    private let controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false

    var isAvailable: Bool { controller != nil }

    private override init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        controller = key.isEmpty || feed.isEmpty ? nil
            : SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        super.init()
        controller?.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true) // a menu bar app: bring the update window forward
        controller.checkForUpdates(sender)
    }
}

extension Updates: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(checkForUpdates(_:)) ? canCheck : true
    }
}
