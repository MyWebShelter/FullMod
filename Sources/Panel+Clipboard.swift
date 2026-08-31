import SwiftUI
import Charts

// MARK: - 5. Pano geçmişi

struct ClipboardView: View {
    let clipboard: ClipboardManager
    @ObservedObject private var store: Store
    @State private var query = ""
    @State private var category: Category = .all
    @State private var selected: String?

    init(clipboard: ClipboardManager) { self.clipboard = clipboard; store = clipboard.store }

    private var items: [Item] {
        let q = query.lowercased()
        let list = clipboard.store.items.filter { it in
            (category == .all || Category.of(it) == category) && (q.isEmpty || it.text.lowercased().contains(q) || (it.app ?? "").lowercased().contains(q))
        }
        return list.filter { $0.pinned == true } + list.filter { $0.pinned != true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pano Geçmişi").font(.largeTitle.bold())
                Spacer()
                Text("\(clipboard.store.items.count) / \(clipboard.store.config.maxItems)").foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                TextField("Ara…", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 360)
                Picker("", selection: $category) { ForEach(Category.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Spacer()
            }
            List(items, id: \.hash, selection: $selected) { it in
                ClipboardRow(item: it, store: clipboard.store)
                    .contextMenu {
                        Button("Yapıştır") { clipboard.pasteFromMenu(hash: it.hash) }
                        Button("Panoya al") { clipboard.putOnPasteboard(it) }
                        Button(it.pinned == true ? "Sabitlemeyi kaldır" : "Sabitle") { clipboard.store.togglePin(hash: it.hash) }
                        if let src = it.src { Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: src)]) } }
                        Divider()
                        Button("Sil", role: .destructive) { clipboard.store.remove(hash: it.hash) }
                    }
                    .tag(it.hash)
            }
            HStack {
                Text("Satıra sağ tık: yapıştır, sabitle, sil. Ekran görüntüleri (⌘⇧3/4) otomatik eklenir.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let h = selected, let i = clipboard.store.index(of: h) {
                    let it = clipboard.store.items[i]
                    Button(it.pinned == true ? "Sabitlemeyi kaldır" : "Sabitle") { clipboard.store.togglePin(hash: h) }
                    Button("Panoya al") { clipboard.putOnPasteboard(it) }
                    Button("Sil") { clipboard.store.remove(hash: h); selected = nil }
                }
            }
        }
        .padding(24)
    }
}

struct ClipboardRow: View {
    let item: Item
    let store: Store
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"; f.locale = Locale(identifier: "tr_TR"); return f }()

    var body: some View {
        HStack(spacing: 12) {
            thumb.frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if item.pinned == true { Image(systemName: "pin.fill").foregroundStyle(.orange) }
        }
        .padding(.vertical, 4)
    }

    private var title: String {
        switch Category.of(item) {
        case .image: return item.text.isEmpty ? (item.src != nil ? "Ekran görüntüsü" : "Resim") : oneLine(item.text, 160)
        case .file: return item.text.split(separator: "\n").map { (String($0) as NSString).lastPathComponent }.joined(separator: ", ")
        default: return oneLine(item.text, 200)
        }
    }
    private var subtitle: String {
        var parts: [String] = []
        if let w = item.w, let h = item.h { parts.append("\(w)×\(h)") }
        if item.kind != "image" { parts.append("\(item.text.count) karakter") }
        if let a = item.app, !a.isEmpty { parts.append(a) }
        parts.append(Self.time.string(from: Date(timeIntervalSince1970: item.ts)))
        return parts.joined(separator: " · ")
    }
    @ViewBuilder private var thumb: some View {
        if item.kind == "image", let img = store.thumbnail(for: item) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
        } else {
            Image(systemName: Category.of(item) == .link ? "link" : Category.of(item) == .file ? "doc" : "text.alignleft")
                .font(.title2).foregroundStyle(.secondary)
        }
    }
}
