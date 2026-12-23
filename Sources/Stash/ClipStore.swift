import AppKit
import CryptoKit

enum ClipKind: String, Codable {
    case text, image, file
}

struct ClipItem: Codable, Identifiable, Equatable {
    let id: UUID
    var kind: ClipKind
    /// Text content, or newline-joined paths for files.
    var text: String?
    /// File name inside the images folder, for image clips.
    var imageFile: String?
    var filePaths: [String]?
    var sourceApp: String?
    var sourceBundleID: String?
    var createdAt: Date
    var pinned: Bool
    /// Content fingerprint used to de-duplicate.
    var fingerprint: String
    /// Formatted versions of a text clip, when the source app provided them.
    var rtf: Data? = nil
    var html: Data? = nil

    var hasFormatting: Bool { rtf != nil || html != nil }

    /// The same clip without formatting.
    var plain: ClipItem {
        var copy = self
        copy.rtf = nil
        copy.html = nil
        return copy
    }

    /// One-line label for the list.
    var title: String {
        switch kind {
        case .text:
            let flat = (text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            return String(flat.prefix(300))
        case .image:
            return "Image"
        case .file:
            let paths = filePaths ?? []
            let first = (paths.first as NSString?)?.lastPathComponent ?? "File"
            return paths.count > 1 ? "\(first) + \(paths.count - 1) more" : first
        }
    }
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

@MainActor
final class ClipStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    /// Unpinned items beyond this count are dropped (oldest first).
    var maxItems = 1000

    private let dir: URL
    private let imagesDir: URL
    private let dbURL: URL
    /// Unencrypted history written by Stash 1.0; migrated on launch.
    private let legacyURL: URL
    /// Nil when history can't be opened safely. Nothing is written to disk then.
    private var vault: Vault?
    private let saveQueue = DispatchQueue(label: "dev.local.stash.save", qos: .utility)
    private var saveScheduled = false
    private let imageCache = NSCache<NSString, NSImage>()

    /// True when existing history couldn't be opened, so new clips live in memory only.
    var isLocked: Bool { vault == nil }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stash", isDirectory: true)
    }

    init(directory: URL = ClipStore.defaultDirectory,
         key: () throws -> SymmetricKey = { try KeychainKey.loadOrCreate() }) {
        dir = directory
        imagesDir = dir.appendingPathComponent("images", isDirectory: true)
        dbURL = dir.appendingPathComponent("history.enc")
        legacyURL = dir.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        do {
            vault = Vault(key: try key())
            try load()
        } catch {
            vault = nil
            NSLog("Stash: history unavailable, keeping new clips in memory only: \(error)")
        }
    }

    // MARK: - Mutations

    func add(_ newItem: ClipItem, imageData: Data? = nil) {
        if let idx = items.firstIndex(where: { $0.fingerprint == newItem.fingerprint }) {
            // Already have it: bump to top, refresh metadata.
            var existing = items.remove(at: idx)
            existing.createdAt = newItem.createdAt
            existing.sourceApp = newItem.sourceApp ?? existing.sourceApp
            existing.sourceBundleID = newItem.sourceBundleID ?? existing.sourceBundleID
            existing.rtf = newItem.rtf
            existing.html = newItem.html
            items.insert(existing, at: 0)
        } else {
            var item = newItem
            if let imageData {
                guard let vault else { return }
                let name = "\(item.id.uuidString).enc"
                do {
                    try vault.seal(imageData).write(to: imagesDir.appendingPathComponent(name), options: .atomic)
                    item.imageFile = name
                } catch {
                    NSLog("Stash: failed to save image: \(error)")
                    return
                }
            }
            items.insert(item, at: 0)
        }
        trim()
        save()
    }

    /// Move an item to the top without changing anything else (used after re-pasting it).
    func bump(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }), idx != 0 else { return }
        var item = items.remove(at: idx)
        item.createdAt = Date()
        items.insert(item, at: 0)
        save()
    }

    func togglePin(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].pinned.toggle()
        save()
    }

    func delete(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        removeFiles(of: items[idx])
        items.remove(at: idx)
        save()
    }

    func clear(keepPinned: Bool) {
        let (keep, drop) = items.reduce(into: ([ClipItem](), [ClipItem]())) { acc, item in
            if keepPinned && item.pinned { acc.0.append(item) } else { acc.1.append(item) }
        }
        drop.forEach(removeFiles)
        items = keep
        save()
    }

    // MARK: - Images

    /// Decrypted PNG data for an image clip.
    func imageData(for item: ClipItem) -> Data? {
        guard let name = item.imageFile,
              let raw = try? Data(contentsOf: imagesDir.appendingPathComponent(name)) else { return nil }
        return name.hasSuffix(".png") ? raw : try? vault?.open(raw) // .png: not migrated yet
    }

    func image(for item: ClipItem) -> NSImage? {
        guard let name = item.imageFile else { return nil }
        if let cached = imageCache.object(forKey: name as NSString) { return cached }
        guard let img = imageData(for: item).flatMap(NSImage.init(data:)) else { return nil }
        imageCache.setObject(img, forKey: name as NSString)
        return img
    }

    // MARK: - Persistence

    private func trim() {
        var unpinnedSeen = 0
        var kept: [ClipItem] = []
        for item in items {
            if item.pinned { kept.append(item); continue }
            unpinnedSeen += 1
            if unpinnedSeen <= maxItems { kept.append(item) } else { removeFiles(of: item) }
        }
        items = kept
    }

    private func removeFiles(of item: ClipItem) {
        if let name = item.imageFile {
            imageCache.removeObject(forKey: name as NSString)
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
        }
    }

    /// Throws when history exists but can't be read or set aside, so it is never overwritten.
    private func load() throws {
        guard let vault else { return }
        if FileManager.default.fileExists(atPath: dbURL.path) {
            let data = try Data(contentsOf: dbURL)
            do {
                items = try Self.decode(vault.open(data))
            } catch {
                try setAside(dbURL, reason: error)
            }
        }
        try migrateLegacy(vault)
    }

    /// Encrypts history and images left by Stash 1.0. Originals go only once the encrypted copy is on disk.
    private func migrateLegacy(_ vault: Vault) throws {
        let fm = FileManager.default
        var merged = items
        let hasLegacy = fm.fileExists(atPath: legacyURL.path)
        if hasLegacy {
            let data = try Data(contentsOf: legacyURL)
            do {
                let known = Set(items.map(\.fingerprint))
                let old = try Self.decode(data).filter { !known.contains($0.fingerprint) }
                merged += old
                if !items.isEmpty { merged.sort { $0.createdAt > $1.createdAt } }
            } catch {
                try setAside(legacyURL, reason: error)
            }
        }

        var plainImages: [URL] = []
        for i in merged.indices {
            guard let name = merged[i].imageFile, name.hasSuffix(".png") else { continue }
            let source = imagesDir.appendingPathComponent(name)
            guard let png = try? Data(contentsOf: source) else { continue }
            let newName = (name as NSString).deletingPathExtension + ".enc"
            try vault.seal(png).write(to: imagesDir.appendingPathComponent(newName), options: .atomic)
            merged[i].imageFile = newName
            plainImages.append(source)
        }

        guard hasLegacy || !plainImages.isEmpty else { return }
        try Self.write(merged, to: dbURL, vault: vault)
        items = merged
        if fm.fileExists(atPath: legacyURL.path) { try fm.removeItem(at: legacyURL) }
        for url in plainImages { try? fm.removeItem(at: url) }
    }

    /// Renames an unreadable file so the next save can't overwrite it.
    private func setAside(_ url: URL, reason: Error) throws {
        let stamp = Int(Date().timeIntervalSince1970)
        let name = "history.unreadable-\(stamp)-\(UUID().uuidString.prefix(4)).\(url.pathExtension)"
        try FileManager.default.moveItem(at: url, to: dir.appendingPathComponent(name))
        NSLog("Stash: could not read \(url.lastPathComponent), kept it as \(name): \(reason)")
    }

    /// Saves shortly, off the main thread. Changes made in the meantime share one write.
    private func save() {
        guard vault != nil, !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.writeIfScheduled() }
        }
    }

    private func writeIfScheduled() {
        guard saveScheduled, let vault else { return }
        saveScheduled = false
        let snapshot = items
        let url = dbURL
        saveQueue.async {
            do {
                try Self.write(snapshot, to: url, vault: vault)
            } catch {
                NSLog("Stash: failed to save history: \(error)")
            }
        }
    }

    /// Writes pending changes and waits for them to reach disk. Call before quitting.
    func flush() {
        writeIfScheduled()
        saveQueue.sync {}
    }

    private nonisolated static func write(_ items: [ClipItem], to url: URL, vault: Vault) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try vault.seal(encoder.encode(items)).write(to: url, options: .atomic)
    }

    private nonisolated static func decode(_ data: Data) throws -> [ClipItem] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ClipItem].self, from: data)
    }
}
