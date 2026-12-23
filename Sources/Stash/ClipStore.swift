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
    private let imageCache = NSCache<NSString, NSImage>()

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = support.appendingPathComponent("Stash", isDirectory: true)
        imagesDir = dir.appendingPathComponent("images", isDirectory: true)
        dbURL = dir.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        load()
    }

    // MARK: - Mutations

    func add(_ newItem: ClipItem, imageData: Data? = nil) {
        if let idx = items.firstIndex(where: { $0.fingerprint == newItem.fingerprint }) {
            // Already have it: bump to top, refresh metadata.
            var existing = items.remove(at: idx)
            existing.createdAt = newItem.createdAt
            existing.sourceApp = newItem.sourceApp ?? existing.sourceApp
            existing.sourceBundleID = newItem.sourceBundleID ?? existing.sourceBundleID
            items.insert(existing, at: 0)
        } else {
            var item = newItem
            if let imageData {
                let name = "\(item.id.uuidString).png"
                do {
                    try imageData.write(to: imagesDir.appendingPathComponent(name), options: .atomic)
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

    func imageURL(for item: ClipItem) -> URL? {
        item.imageFile.map { imagesDir.appendingPathComponent($0) }
    }

    func image(for item: ClipItem) -> NSImage? {
        guard let name = item.imageFile else { return nil }
        if let cached = imageCache.object(forKey: name as NSString) { return cached }
        guard let img = NSImage(contentsOf: imagesDir.appendingPathComponent(name)) else { return nil }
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

    private func load() {
        guard let data = try? Data(contentsOf: dbURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        items = (try? decoder.decode([ClipItem].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: dbURL, options: .atomic)
    }
}
