import AppKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var store: ClipStore
    let onPick: (ClipItem, Bool) -> Void

    @FocusState private var searchFocused: Bool

    var body: some View {
        let items = model.filtered
        VStack(spacing: 0) {
            searchBar
            Divider()
            HStack(spacing: 0) {
                list(items)
                    .frame(width: 340)
                Divider()
                PreviewPane(item: model.selectedItem, store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer(count: items.count)
        }
        .onAppear { searchFocused = true }
        .onChange(of: model.focusTick) { searchFocused = true }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search clipboard history", text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFocused)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func list(_ items: [ClipItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ClipRow(item: item, index: index, selected: item.id == model.selection, store: store)
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { onPick(item, true) }
                            .onTapGesture { model.selection = item.id }
                            .contextMenu {
                                Button("Paste") { onPick(item, true) }
                                if item.hasFormatting {
                                    Button("Paste as Plain Text") { onPick(item.plain, true) }
                                }
                                Button("Copy") { onPick(item, false) }
                                Button(item.pinned ? "Unpin" : "Pin") { store.togglePin(item.id) }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    model.selection = item.id
                                    model.deleteSelected()
                                }
                            }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .overlay {
                if items.isEmpty {
                    Text(model.query.isEmpty ? "Nothing copied yet" : "No matches")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func footer(count: Int) -> some View {
        HStack(spacing: 14) {
            Text(counted(count, "item"))
            Spacer()
            hint("↵", "Paste")
            hint("⇧↵", "Plain")
            hint("⌘↵", "Copy")
            hint("⌘P", "Pin")
            hint("⌘⌫", "Delete")
            hint("esc", "Close")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.monospaced())
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            Text(label)
        }
    }
}

// MARK: - Row

struct ClipRow: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    let store: ClipStore

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.accentColor.opacity(0.28) : Color.clear)
        )
    }

    private var subtitle: String {
        let time = Formatters.relative.localizedString(for: item.createdAt, relativeTo: Date())
        if let app = item.sourceApp { return "\(app) · \(time)" }
        return time
    }

    @ViewBuilder
    private var icon: some View {
        switch item.kind {
        case .image:
            if let img = store.image(for: item) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 26, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "photo")
            }
        case .file:
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.filePaths?.first ?? "/"))
                .resizable()
        case .text:
            if let appIcon = AppIcons.icon(for: item.sourceBundleID) {
                Image(nsImage: appIcon).resizable()
            } else {
                Image(systemName: "doc.text")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Preview

struct PreviewPane: View {
    let item: ClipItem?
    let store: ClipStore

    private let previewLimit = 30_000

    var body: some View {
        if let item {
            VStack(spacing: 0) {
                content(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                metadata(item)
            }
        } else {
            Text("Select an item")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func content(_ item: ClipItem) -> some View {
        switch item.kind {
        case .text:
            let text = item.text ?? ""
            let shown = text.count > previewLimit ? String(text.prefix(previewLimit)) + "\n\n… (truncated in preview)" : text
            ScrollView {
                Text(shown)
                    .font(.system(size: 12.5, design: looksLikeCode(text) ? .monospaced : .default))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(14)
            }
        case .image:
            if let img = store.image(for: item) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .padding(14)
            } else {
                Text("Image missing").foregroundStyle(.secondary)
            }
        case .file:
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(item.filePaths ?? [], id: \.self) { path in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                .resizable()
                                .frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((path as NSString).lastPathComponent)
                                Text((path as NSString).deletingLastPathComponent)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
    }

    private func metadata(_ item: ClipItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Source", item.sourceApp ?? "Unknown")
            row("Copied", Formatters.absolute.string(from: item.createdAt))
            switch item.kind {
            case .text:
                let text = item.text ?? ""
                let lines = text.split(whereSeparator: \.isNewline).count
                row("Size", "\(counted(text.count, "character")) · \(counted(lines, "line"))")
            case .image:
                if let rep = store.image(for: item)?.representations.first {
                    row("Size", "\(rep.pixelsWide) × \(rep.pixelsHigh) px")
                }
            case .file:
                row("Files", "\(item.filePaths?.count ?? 0)")
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .lineLimit(1)
        }
    }

    private func looksLikeCode(_ text: String) -> Bool {
        let sample = text.prefix(2000)
        let codeChars = sample.filter { "{}();=<>[]$".contains($0) }.count
        return sample.contains("\n") && codeChars * 25 > sample.count
    }
}

// MARK: - Helpers

/// "1 line", "2 lines"
func counted(_ n: Int, _ noun: String) -> String {
    "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")"
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}

enum Formatters {
    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static let absolute: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}
