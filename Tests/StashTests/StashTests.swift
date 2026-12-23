import AppKit
import Carbon
import CryptoKit
import Foundation
import Security
import Testing
@testable import Stash

@MainActor
final class StashTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StashTests-\(UUID().uuidString)")
    let key = SymmetricKey(size: .bits256)
    let pasteboard = NSPasteboard(name: .init("StashTests-\(UUID().uuidString)"))

    var db: URL { dir.appendingPathComponent("history.enc") }
    var legacy: URL { dir.appendingPathComponent("history.json") }
    var images: URL { dir.appendingPathComponent("images") }

    init() throws {
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: dir)
        pasteboard.releaseGlobally()
    }

    func makeStore() -> ClipStore { ClipStore(directory: dir, key: { self.key }) }

    func clip(_ text: String, kind: ClipKind = .text) -> ClipItem {
        ClipItem(id: UUID(), kind: kind, text: text, createdAt: Date(), pinned: false, fingerprint: "t:" + text)
    }

    func png() throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    func setAsideFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("history.unreadable-") }
    }

    // MARK: Persistence

    @Test func roundTripsAndIsNotReadableOnDisk() throws {
        let store = makeStore()
        store.add(clip("hunter2-secret"))
        store.flush()
        let raw = try Data(contentsOf: db)
        #expect(raw.range(of: Data("hunter2-secret".utf8)) == nil)
        #expect(makeStore().items.map(\.text) == ["hunter2-secret"])
    }

    @Test func imagesAreEncryptedAndReadable() throws {
        let data = try png()
        let store = makeStore()
        store.add(clip("i", kind: .image), imageData: data)
        store.flush()
        let reloaded = makeStore()
        let item = try #require(reloaded.items.first)
        #expect(try Data(contentsOf: images.appendingPathComponent(#require(item.imageFile))) != data)
        #expect(reloaded.imageData(for: item) == data)
        #expect(reloaded.image(for: item) != nil)
    }

    @Test func savesWithoutFlushAndCoalesces() async throws {
        let store = makeStore()
        for i in 0..<50 { store.add(clip("n\(i)")) }
        #expect(!FileManager.default.fileExists(atPath: db.path)) // not written synchronously
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: db.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(makeStore().items.count == 50)
    }

    // MARK: Never losing history

    @Test func unreadableHistoryIsSetAside() throws {
        let junk = Data("not a history file, but maybe recoverable".utf8)
        try junk.write(to: db)
        let store = makeStore()
        store.add(clip("new"))
        store.flush()
        let kept = try setAsideFiles()
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: #require(kept.first)) == junk)
        #expect(makeStore().items.map(\.text) == ["new"])
    }

    @Test func corruptLegacyHistoryIsSetAside() throws {
        let junk = Data("[{\"id\":".utf8)
        try junk.write(to: legacy)
        let store = makeStore()
        #expect(store.items.isEmpty)
        #expect(!store.isLocked)
        #expect(try Data(contentsOf: #require(setAsideFiles().first)) == junk)
    }

    @Test func deniedKeychainLeavesHistoryUntouched() throws {
        let first = makeStore()
        first.add(clip("keep me"))
        first.flush()
        let before = try Data(contentsOf: db)

        let locked = ClipStore(directory: dir, key: { throw KeychainError(status: errSecAuthFailed) })
        #expect(locked.isLocked)
        locked.add(clip("memory only"))
        locked.flush()
        #expect(locked.items.count == 1)
        #expect(try Data(contentsOf: db) == before)
        #expect(makeStore().items.map(\.text) == ["keep me"])
    }

    // MARK: Migration

    /// Exactly what 1.0 wrote: no rtf/html keys, nil fields omitted, plain PNG files.
    func writeLegacy(imageName: String) throws {
        let json = """
        [{"id":"\(UUID().uuidString)","kind":"text","text":"old text","sourceApp":"Notes",\
        "createdAt":"2026-12-01T10:00:00Z","pinned":true,"fingerprint":"text:a"},\
        {"id":"\(UUID().uuidString)","kind":"image","imageFile":"\(imageName)",\
        "createdAt":"2026-12-01T09:00:00Z","pinned":false,"fingerprint":"img:b"}]
        """
        try Data(json.utf8).write(to: legacy)
    }

    @Test func migratesLegacyHistory() throws {
        let data = try png()
        try data.write(to: images.appendingPathComponent("a.png"))
        try writeLegacy(imageName: "a.png")
        _ = makeStore()
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(!FileManager.default.fileExists(atPath: images.appendingPathComponent("a.png").path))
        let store = makeStore()
        #expect(store.items.map(\.fingerprint) == ["text:a", "img:b"])
        #expect(store.items[0].pinned)
        #expect(store.imageData(for: store.items[1]) == data)
    }

    @Test func mergesLegacyIntoExistingHistory() throws {
        let store = makeStore()
        store.add(clip("newer"))
        store.flush()
        try writeLegacy(imageName: "missing.png")
        #expect(makeStore().items.map(\.fingerprint) == ["t:newer", "text:a", "img:b"])
    }

    // MARK: Formatting

    @Test func capturesAndRestoresFormatting() throws {
        let store = makeStore()
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard)
        let rtf = Data("{\\rtf1\\b bold}".utf8), html = Data("<b>bold</b>".utf8)
        pasteboard.clearContents()
        pasteboard.setString("bold", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)
        pasteboard.setData(html, forType: .html)
        monitor.poll()
        store.flush()

        let item = try #require(makeStore().items.first)
        Paster.write(item, store: store, to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "bold")
        #expect(pasteboard.data(forType: .rtf) == rtf)
        #expect(pasteboard.data(forType: .html) == html)

        Paster.write(item.plain, store: store, to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "bold")
        #expect(pasteboard.data(forType: .rtf) == nil)
        #expect(pasteboard.data(forType: .html) == nil)
    }

    @Test func oversizedFormattingKeepsPlainText() throws {
        let store = makeStore()
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("big", forType: .string)
        pasteboard.setData(Data(count: 1024 * 1024 + 1), forType: .html)
        monitor.poll()
        #expect(store.items.first?.text == "big")
        #expect(store.items.first?.hasFormatting == false)
    }

    @Test func skipsConcealedContent() {
        let store = makeStore()
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("password", forType: .string)
        pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        monitor.poll()
        #expect(store.items.isEmpty)
    }

    // MARK: Labels

    @Test func countsUseSingularForOne() {
        #expect(counted(1, "line") == "1 line")
        #expect(counted(0, "line") == "0 lines")
        #expect(counted(2, "character") == "2 characters")
    }

    // MARK: Hotkey

    @Test func hotKeyAlreadyTakenFailsCleanly() throws {
        let mods = cmdKey | optionKey | controlKey | shiftKey
        let first = try #require(HotKey(keyCode: kVK_F19, modifiers: mods) {})
        #expect(HotKey(keyCode: kVK_F19, modifiers: mods) {} == nil)
        withExtendedLifetime(first) {}
    }

    // MARK: Keychain

    @Test func keychainKeyIsStable() throws {
        let service = "dev.local.stash.tests.\(UUID().uuidString)"
        defer {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                           kSecAttrService as String: service] as CFDictionary)
        }
        let first = try KeychainKey.loadOrCreate(service: service)
        #expect(try KeychainKey.loadOrCreate(service: service) == first)
    }
}
