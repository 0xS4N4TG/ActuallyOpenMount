import AppKit
import Carbon
import SwiftUI

@main
enum SealdriveMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar app, no Dock icon
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel.shared
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
    private var searchPanel: QuickSearchPanel?
    private var hotKey: HotKey?
    private let dropTarget = StatusDropTarget()
    private var iconObserver: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBar()
        setUpMainMenu()
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            self?.toggleSearch()
        }
        Task {
            await model.start()
            if model.phase != .ready { showWindow(tab: nil) }
        }
        iconObserver = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateIcon()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let pending = max(model.status.pendingUploads, model.status.uploadList.count)
        if pending > 0 {
            let alert = NSAlert()
            alert.messageText = pending == 1 ? "1 file is still uploading" : "\(pending) files are still uploading"
            alert.informativeText = "Sealdrive will finish these uploads before it quits, so nothing is lost. On a slow connection this can take a while."
            alert.addButton(withTitle: "Finish and Quit")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        Task {
            await model.engine.shutdown(timeout: 15 * 60)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(tab: nil)
        return true
    }

    // MARK: Menu bar

    private func setUpMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = Self.icon("externaldrive.fill.badge.checkmark")
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.toolTip = "Sealdrive"
            // Dropping files on the icon copies them into the drive.
            button.window?.registerForDraggedTypes([.fileURL])
            button.window?.delegate = dropTarget
        }
        dropTarget.onEnter = { [weak self] in self?.showPopover() }
        dropTarget.onDrop = { [weak self] urls in
            self?.showPopover()
            self?.model.handleDrop(urls)
        }

        let root = MenuBarView(
            openWindow: { [weak self] tab in self?.popover.performClose(nil); self?.showWindow(tab: tab) },
            openSearch: { [weak self] in self?.popover.performClose(nil); self?.toggleSearch() },
            quit: { NSApp.terminate(nil) }
        ).environmentObject(model)
        popover.contentViewController = NSHostingController(rootView: root)
        popover.behavior = .transient
        popover.animates = true
    }

    private static func icon(_ name: String) -> NSImage? {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Sealdrive")
        img?.isTemplate = true
        return img
    }

    private func updateIcon() {
        let s = model.status
        let name: String
        if model.phase != .ready || !s.connected {
            name = "externaldrive"
        } else if s.paused && s.isUploading {
            name = "pause.circle"
        } else if s.isUploading {
            name = "arrow.up.circle"
        } else {
            name = "externaldrive.fill.badge.checkmark"
        }
        if statusItem.button?.image?.accessibilityDescription != name {
            let img = NSImage(systemSymbolName: name, accessibilityDescription: name)
            img?.isTemplate = true
            statusItem.button?.image = img
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown { popover.performClose(sender) } else { showPopover() }
    }

    private func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: Main window

    func showWindow(tab: WindowTab?) {
        if let tab { model.tab = tab }
        if window == nil {
            let host = NSHostingController(rootView: MainWindowView().environmentObject(model))
            let w = NSWindow(contentViewController: host)
            w.title = "Sealdrive"
            w.setContentSize(NSSize(width: 780, height: 540))
            w.minSize = NSSize(width: 640, height: 440)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("SealdriveMain")
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Quick search (⌃⌥O)

    func toggleSearch() {
        if searchPanel == nil {
            searchPanel = QuickSearchPanel(model: model)
        }
        searchPanel?.toggle()
    }

    // MARK: Menu (for ⌘Q, ⌘W, copy/paste in text fields)

    private func setUpMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Sealdrive", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Sealdrive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = win
        NSApp.mainMenu = main
    }
}

/// Receives files dragged onto the menu bar icon. NSWindow passes dragging
/// calls to its delegate when no view in it takes them.
final class StatusDropTarget: NSObject, NSWindowDelegate, NSDraggingDestination {
    var onEnter: () -> Void = {}
    var onDrop: ([URL]) -> Void = { _ in }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onEnter()
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }
}

/// System-wide shortcut through Carbon's RegisterEventHotKey. It needs no
/// Accessibility permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let hk = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { hk.action() }
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x5344_5256), id: 1) // "SDRV"
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
