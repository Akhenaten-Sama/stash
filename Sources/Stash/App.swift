import AppKit
import Carbon
import ServiceManagement

@main
enum StashApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = ClipStore()
    private lazy var monitor = ClipboardMonitor(store: store)
    private var panel: PanelController!
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var sigterm: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PanelController(store: store) { [weak self] item, paste in
            self?.use(item, paste: paste)
        }
        monitor.start()
        quitCleanlyOnSIGTERM()
        setUpStatusItem()

        // ⌥⌘V opens the history panel.
        hotKey = HotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | optionKey) { [weak self] in
            self?.panel.toggle()
        }
        if hotKey == nil {
            NSLog("Stash: could not register ⌥⌘V (another app may own it)")
        }

        // Ask for Accessibility once, so Return can paste straight into the app you're in.
        if !Paster.hasAccessibility && !UserDefaults.standard.bool(forKey: "askedAccessibility") {
            UserDefaults.standard.set(true, forKey: "askedAccessibility")
            Paster.requestAccessibility()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.flush()
    }

    /// `pkill Stash` (used by build.sh --install) should save pending changes too.
    private func quitCleanlyOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        sigterm = source
    }

    private func use(_ item: ClipItem, paste: Bool) {
        Paster.write(item, store: store)
        monitor.skipCurrentChange()
        store.bump(item.id)

        guard paste else { return }
        guard Paster.hasAccessibility else {
            // Item is on the clipboard; ⌘V works manually until permission is granted.
            Paster.requestAccessibility()
            return
        }
        // Give the target app a beat to regain key focus after the panel closes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            Paster.sendPasteKeystroke()
        }
    }

    // MARK: - Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateStatusIcon() {
        let name = monitor.isPaused ? "clipboard" : "doc.on.clipboard"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Stash")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = monitor.isPaused
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let open = item("Open Clipboard History", #selector(openPanel), key: "v")
        open.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(open)
        menu.addItem(.separator())

        if store.isLocked {
            menu.addItem(NSMenuItem(title: "History Locked – New Clips Won't Be Saved", action: nil, keyEquivalent: ""))
        }
        let pause = item("Pause Capturing", #selector(togglePause))
        pause.state = monitor.isPaused ? .on : .off
        menu.addItem(pause)
        menu.addItem(item("Clear History (Keep Pinned)…", #selector(clearUnpinned)))
        menu.addItem(item("Clear Everything…", #selector(clearAll)))
        menu.addItem(.separator())

        if Paster.hasAccessibility {
            let ok = NSMenuItem(title: "Auto-paste Enabled", action: nil, keyEquivalent: "")
            ok.state = .on
            menu.addItem(ok)
        } else {
            menu.addItem(item("Enable Auto-paste (Accessibility)…", #selector(openAccessibility)))
        }
        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Show Data Folder", #selector(showDataFolder)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Stash", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openPanel() { panel.show() }

    @objc private func togglePause() {
        monitor.isPaused.toggle()
        updateStatusIcon()
    }

    @objc private func clearUnpinned() {
        if confirm("Clear clipboard history?", "Pinned items are kept.") { store.clear(keepPinned: true) }
    }

    @objc private func clearAll() {
        if confirm("Clear everything?", "This removes all items, including pinned ones.") { store.clear(keepPinned: false) }
    }

    @objc private func openAccessibility() {
        Paster.requestAccessibility()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    @objc private func showDataFolder() {
        NSWorkspace.shared.open(ClipStore.defaultDirectory)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func confirm(_ title: String, _ detail: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
    }
}
