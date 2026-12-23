import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
@testable import Stash

/// Draws the real panel over made-up clips for the README. Run through scripts/screenshots.sh.
@MainActor
struct ScreenshotTests {
    nonisolated static let output = ProcessInfo.processInfo.environment["STASH_SCREENSHOTS"]

    @Test(.enabled(if: output != nil)) func drawPanel() async throws {
        let out = URL(fileURLWithPath: try #require(Self.output))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StashShots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let store = ClipStore(directory: dir, key: { key })
        let pdf = dir.appendingPathComponent("Invoice 1042.pdf")
        try Data().write(to: pdf)

        let code = """
        func greet(_ name: String) -> String {
            guard !name.isEmpty else {
                return "Hello!"
            }
            return "Hello, \\(name)!"
        }
        """
        // Newest first: minutes ago, app, content
        let clips: [(Double, String, String, ClipKind, String)] = [
            (0.2, "Code", "com.microsoft.VSCode", .text, code),
            (4, "Safari", "com.apple.Safari", .text, "https://developer.apple.com/documentation/swiftui"),
            (11, "Preview", "com.apple.Preview", .image, "sunset"),
            (26, "Finder", "com.apple.finder", .file, pdf.path),
            (58, "Notes", "com.apple.Notes", .text, "Oat milk, coffee beans, lemons, sourdough"),
            (130, "Terminal", "com.apple.Terminal", .text, "git log --oneline --graph --all"),
            (300, "Mail", "com.apple.mail", .text, "Thanks, Thursday at 2 works for me. See you then!"),
            (1500, "Notes", "com.apple.Notes", .text, "221B Baker Street, London NW1 6XE"),
        ]
        for (minutes, app, bundle, kind, text) in clips.reversed() {
            var item = ClipItem(id: UUID(), kind: kind, sourceApp: app, sourceBundleID: bundle,
                                createdAt: Date(timeIntervalSinceNow: -minutes * 60), pinned: false, fingerprint: text)
            if kind != .image { item.text = text }
            if kind == .file { item.filePaths = [text] }
            store.add(item, imageData: kind == .image ? try sunset() : nil)
        }
        store.togglePin(try #require(store.items.last).id)

        let model = PanelModel(store: store)
        model.reset()
        try await draw(model, store, .darkAqua, selecting: store.items.first, to: out.appendingPathComponent("panel-dark.png"))
        model.query = "image"
        try await draw(model, store, .aqua, selecting: model.filtered.first, to: out.appendingPathComponent("panel-light.png"))
    }

    private func draw(_ model: PanelModel, _ store: ClipStore, _ look: NSAppearance.Name,
                      selecting item: ClipItem?, to url: URL) async throws {
        _ = NSApplication.shared
        let size = NSSize(width: 820, height: 500)
        let view = NSHostingView(rootView: PanelView(model: model, store: store) { _, _ in }
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        // Never shown on screen.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: look)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        // Focusing the search field resets the selection and highlights its text.
        model.selection = item?.id
        (window.firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: model.query.utf16.count, length: 0))
        try await Task.sleep(for: .milliseconds(300))

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)

        // Round the corners, as the real panel's window does.
        let final = try #require(rep.copy() as? NSBitmapImageRep)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: final)
        NSGraphicsContext.current?.cgContext.clear(CGRect(origin: .zero, size: size))
        let edge = NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        edge.addClip()
        rep.draw(in: NSRect(origin: .zero, size: size))
        NSColor.gray.withAlphaComponent(0.5).setStroke()
        edge.stroke()
        NSGraphicsContext.restoreGraphicsState()
        try #require(final.representation(using: .png, properties: [:])).write(to: url)
    }

    private func sunset() throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(colors: [.systemOrange, .systemPink, .systemIndigo])?.draw(in: NSRect(x: 0, y: 0, width: 1200, height: 800), angle: 90)
        NSColor(white: 1, alpha: 0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: 720, y: 300, width: 190, height: 190)).fill()
        for (alpha, points) in [(0.35, [(0, 260), (300, 470), (560, 280), (850, 430), (1200, 240)]),
                                (0.65, [(0, 150), (240, 250), (520, 130), (900, 290), (1200, 120)])] {
            let hills = NSBezierPath()
            hills.move(to: .zero)
            points.forEach { hills.line(to: NSPoint(x: $0.0, y: $0.1)) }
            hills.line(to: NSPoint(x: 1200, y: 0))
            hills.close()
            NSColor(srgbRed: 0.1, green: 0.08, blue: 0.25, alpha: alpha).setFill()
            hills.fill()
        }
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
