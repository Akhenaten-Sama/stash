import AppKit
import SwiftUI

/// A panel that can take keyboard focus without activating Stash,
/// so the app you were typing in stays frontmost and receives the paste.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelModel: ObservableObject {
    @Published var query = "" {
        didSet { selection = filtered.first?.id }
    }
    @Published var selection: UUID?
    /// Bumped every time the panel opens so the search field grabs focus.
    @Published var focusTick = 0

    let store: ClipStore

    init(store: ClipStore) { self.store = store }

    /// Pinned items first, then most recent.
    var filtered: [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matches = store.items.filter { item in
            guard !q.isEmpty else { return true }
            if let text = item.text, text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return true }
            if let app = item.sourceApp, app.lowercased().contains(q) { return true }
            if item.kind == .image && "image".hasPrefix(q) { return true }
            return false
        }
        return matches.filter(\.pinned) + matches.filter { !$0.pinned }
    }

    var selectedItem: ClipItem? {
        guard let selection else { return nil }
        return store.items.first { $0.id == selection }
    }

    func reset() {
        query = ""
        selection = filtered.first?.id
    }

    func move(_ delta: Int) {
        let list = filtered
        guard !list.isEmpty else { selection = nil; return }
        let current = list.firstIndex { $0.id == selection } ?? -1
        let next = min(max(current + delta, 0), list.count - 1)
        selection = list[next].id
    }

    func deleteSelected() {
        let list = filtered
        guard let selection, let idx = list.firstIndex(where: { $0.id == selection }) else { return }
        store.delete(selection)
        let remaining = filtered
        self.selection = remaining.isEmpty ? nil : remaining[min(idx, remaining.count - 1)].id
    }

    func togglePinSelected() {
        guard let selection else { return }
        store.togglePin(selection)
    }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let model: PanelModel
    private let panel: KeyPanel
    private var keyMonitor: Any?
    private let onPick: (ClipItem, Bool) -> Void

    var isVisible: Bool { panel.isVisible }

    /// - Parameter onPick: called with the item and `true` to paste, `false` to only copy.
    init(store: ClipStore, onPick: @escaping (ClipItem, Bool) -> Void) {
        self.model = PanelModel(store: store)
        self.onPick = onPick
        self.panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 500),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach {
            panel.standardWindowButton($0)?.isHidden = true
        }
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 560, height: 320)
        panel.delegate = self

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active

        let host = NSHostingView(rootView: PanelView(
            model: model,
            store: store,
            onPick: { [weak self] item, paste in self?.pick(item, paste: paste) }
        ))
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor),
            host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        model.reset()
        positionOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
        model.focusTick += 1
        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func pick(_ item: ClipItem, paste: Bool) {
        hide()
        onPick(item, paste)
    }

    private func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + visible.height * 0.62 - size.height / 2
        )
        panel.setFrameOrigin(origin)
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true when the event was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        let cmd = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: // esc
            hide(); return true
        case 125: // down
            model.move(1); return true
        case 126: // up
            model.move(-1); return true
        case 36, 76: // return, keypad enter
            let shift = event.modifierFlags.contains(.shift) // ⇧ drops formatting
            if let item = model.selectedItem { pick(shift ? item.plain : item, paste: !cmd) }
            return true
        case 51 where cmd: // ⌘⌫
            model.deleteSelected(); return true
        default:
            break
        }
        guard cmd, let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if chars == "p" {
            model.togglePinSelected(); return true
        }
        if let n = Int(chars), (1...9).contains(n) {
            let list = model.filtered
            if n <= list.count { pick(list[n - 1], paste: true) }
            return true
        }
        return false
    }
}
