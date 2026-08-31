import SwiftUI
import Charts

// MARK: - 3. Disk analizi

struct DiskView: View {
    @ObservedObject var scanner: DiskScanner
    @State private var folder = FileManager.default.homeDirectoryForCurrentUser
    @State private var mode = 0
    @State private var thresholdMB = 500.0
    @State private var oldDays = 180
    @State private var selection = Set<UUID>()
    @State private var confirm: (urls: [URL], permanent: Bool)?
    @State private var errors: [String] = []
    @State private var showConfirm = false
    @State private var showSystem = false
    /// Gezinme yığını: en son öğe gösterilen klasör.
    @State private var path: [DiskNode] = []

    /// Sistem/gizli: nokta ile başlayan, ~/Library ve sistem kökleri.
    static func isSystem(_ url: URL) -> Bool {
        let p = url.path
        if p.hasPrefix("/System") || p.hasPrefix("/usr") || p.hasPrefix("/private") || p.hasPrefix("/Library") || p.hasPrefix("/bin") || p.hasPrefix("/sbin") { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if p.hasPrefix(home + "/Library") { return true }
        return url.pathComponents.contains { $0.hasPrefix(".") && $0.count > 1 }
    }
    private func visible(_ files: [DiskFile]) -> [DiskFile] { showSystem ? files : files.filter { !Self.isSystem($0.url) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Disk Analizi").font(.largeTitle.bold())
                Spacer()
                Toggle("Sistem ve gizli dosyaları göster", isOn: $showSystem).toggleStyle(.checkbox)
                Button("Klasör seç…") { pickFolder() }
                Button(scanner.isScanning ? "Durdur" : "Tara") { scanner.isScanning ? scanner.cancel() : scan(folder) }
                    .keyboardShortcut(.defaultAction)
            }
            if scanner.isScanning {
                HStack { ProgressView().controlSize(.small); Text("Taranıyor: \(scanner.scannedCount) öğe, \(scanner.scannedBytes.readableBytes)") }
                    .font(.callout).foregroundStyle(.secondary)
            } else if scanner.root == nil {
                Text("Bir klasör seçip Tara'ya bas. Ev klasörü birkaç dakika sürebilir.").font(.callout).foregroundStyle(.secondary)
            }
            Picker("", selection: $mode) {
                Text("Harita").tag(0)
                Text("En büyük dosyalar").tag(1)
                Text("Aynı dosyalar").tag(2)
                Text("Uzun süredir açılmamış").tag(3)
                Text("Boyut üstü").tag(4)
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _ in selection = [] }

            Group {
                switch mode {
                case 0: folderView
                case 1: FileListView(title: "En büyük 300 dosya", files: visible(scanner.largest), selection: $selection, scanner: scanner)
                case 2: duplicatesTable
                case 3:
                    FileListView(title: "Uzun süredir açılmamış", files: visible(scanner.old(days: oldDays)), selection: $selection, scanner: scanner) {
                        Picker("", selection: $oldDays) { Text("3 ay").tag(90); Text("6 ay").tag(180); Text("1 yıl").tag(365); Text("2 yıl").tag(730) }
                            .pickerStyle(.segmented).frame(width: 260)
                    }
                default:
                    FileListView(title: "Boyut üstü", files: visible(scanner.files(over: UInt64(thresholdMB * 1_048_576))), selection: $selection, scanner: scanner) {
                        HStack(spacing: 10) {
                            Text("En az " + (thresholdMB >= 1024 ? String(format: "%.1f GB", thresholdMB / 1024) : "\(Int(thresholdMB)) MB"))
                                .monospacedDigit().frame(width: 110, alignment: .leading)
                            Slider(value: $thresholdMB, in: 10...10240, step: 10).frame(width: 300)
                            ForEach([100.0, 500.0, 1024.0, 5120.0], id: \.self) { v in
                                Button(v >= 1024 ? "\(Int(v / 1024)) GB" : "\(Int(v)) MB") { thresholdMB = v }.controlSize(.small)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Text(selection.isEmpty ? "Seçili öğe yok" : "\(selection.count) öğe seçili, \(selectedURLs().map { sizeOf($0) }.reduce(0, +).readableBytes)")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting(selectedURLs()) }.disabled(selection.isEmpty)
                Button("Çöp'e taşı") { confirm = (selectedURLs(), false); showConfirm = true }.disabled(selection.isEmpty)
                Button("Kalıcı sil") { confirm = (selectedURLs(), true); showConfirm = true }.disabled(selection.isEmpty).tint(.red)
            }
            if !errors.isEmpty { Text(errors.joined(separator: "\n")).font(.caption).foregroundStyle(.red) }
        }
        .padding(24)
        .onChange(of: scanner.root?.id) { _ in path = scanner.root.map { [$0] } ?? []; selection = [] }
        .confirmationDialog(confirm?.permanent == true ? "Kalıcı olarak silinsin mi? Geri dönüşü yok." : "Çöp'e taşınsın mı?",
                            isPresented: $showConfirm, titleVisibility: .visible) {
            Button(confirm?.permanent == true ? "Kalıcı sil" : "Çöp'e taşı", role: .destructive) {
                if let c = confirm { errors = scanner.remove(c.urls, permanently: c.permanent); selection = [] }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("\(confirm?.urls.count ?? 0) öğe") }
    }

    private func scan(_ url: URL) { path = []; selection = []; scanner.scan(url) }
    private func enter(_ node: DiskNode) {
        guard node.isDirectory else { return }
        withAnimation(.easeInOut(duration: 0.28)) { path.append(node); selection = [] }
    }
    private func back(to index: Int) { withAnimation(.easeInOut(duration: 0.28)) { path = Array(path.prefix(index + 1)); selection = [] } }

    /// Harita: bulunulan klasörün içeriği alanla orantılı dikdörtgenler; sağda seçilen öğenin bilgisi.
    private var folderView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current = path.last {
                HStack(spacing: 4) {
                    ForEach(Array(path.enumerated()), id: \.element.id) { index, node in
                        if index > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                        Button(node.name) { back(to: index) }
                            .buttonStyle(.plain).fontWeight(index == path.count - 1 ? .semibold : .regular)
                    }
                    if path.count > 1 {
                        Button { back(to: path.count - 2) } label: { Label("Geri", systemImage: "arrow.up.left") }.controlSize(.small)
                    }
                    Spacer()
                    Text(current.size.readableBytes).foregroundStyle(.secondary).monospacedDigit()
                }
                let all = current.sortedChildren ?? []
                let children = all.filter { showSystem || !Self.isSystem($0.url) || $0.url == current.url }
                let hiddenSize = all.filter { !showSystem && Self.isSystem($0.url) && $0.url != current.url }.map(\.size).reduce(0, +)
                HStack(spacing: 12) {
                    TreemapView(nodes: children, total: max(1, current.size), selection: $selection, enter: { enter($0) })
                        .id(current.id)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                    DiskDetailPanel(node: children.first { selection.contains($0.id) } ?? current, isCurrent: !children.contains { selection.contains($0.id) },
                                    showSystem: showSystem, enter: { enter($0) }, trash: { confirm = ([$0.url], false); showConfirm = true })
                        .frame(width: 300)
                }
                HStack {
                    Text("Tıkla: seç · Seçiliye tekrar tıkla: klasöre gir · Geri ile üst klasör").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if hiddenSize > 0 { Text("Gizli/sistem öğeler gösterilmiyor: \(hiddenSize.readableBytes)").font(.caption).foregroundStyle(.secondary) }
                }
            } else {
                Spacer()
            }
        }
    }

    private var duplicatesTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            if scanner.duplicates.isEmpty, !scanner.isFindingDuplicates, !scanner.files.isEmpty {
                Button("Aynı dosyaları bul (1 MB üstü, içerik özeti karşılaştırılır)") { scanner.findDuplicates() }
            }
            if scanner.isFindingDuplicates { HStack { ProgressView().controlSize(.small); Text("Karşılaştırılıyor…") } }
            let groups = scanner.duplicates.filter { showSystem || $0.files.contains { !Self.isSystem($0.url) } }
            if !groups.isEmpty {
                Text("\(groups.count) grup, boşa giden \(groups.map(\.wasted).reduce(0, +).readableBytes). Her grupta bir kopyayı bırakıp diğerlerini seç.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            List(selection: $selection) {
                ForEach(groups) { group in
                    Section("\(group.files.count) kopya · \(group.size.readableBytes) · boşa giden \(group.wasted.readableBytes)") {
                        ForEach(group.files) { f in
                            HStack(spacing: 8) {
                                Image(nsImage: FileIcons.icon(for: f.url)).resizable().frame(width: 18, height: 18)
                                Text(f.name)
                                Text(f.folder).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                            }
                            .tag(f.id)
                            .contextMenu { Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) } }
                        }
                    }
                }
            }
        }
    }

    private func selectedURLs() -> [URL] {
        var urls: [URL] = []
        for file in scanner.files + scanner.largest + scanner.duplicates.flatMap(\.files) where selection.contains(file.id) {
            if !urls.contains(file.url) { urls.append(file.url) }
        }
        if let current = path.last {
            for node in current.sortedChildren ?? [] where selection.contains(node.id) && !node.name.hasSuffix("(1 MB altı)") && !urls.contains(node.url) {
                urls.append(node.url)
            }
        }
        return urls
    }
    private func sizeOf(_ url: URL) -> UInt64 {
        (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize).map { UInt64($0) } ?? 0
    }
    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        if panel.runModal() == .OK, let url = panel.url { folder = url; scan(url) }
    }
}

/// Haritanın sağındaki bilgi paneli: seçilen öğe (yoksa bulunulan klasör).
struct DiskDetailPanel: View {
    let node: DiskNode
    let isCurrent: Bool
    let showSystem: Bool
    let enter: (DiskNode) -> Void
    let trash: (DiskNode) -> Void
    private static let date: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; f.locale = Locale(identifier: "tr_TR"); return f }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: node.url.path)).resizable().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isCurrent ? "Bu klasör" : (node.isDirectory ? "Seçili klasör" : "Seçili dosya")).font(.caption).foregroundStyle(.secondary)
                    Text(node.name).font(.headline).lineLimit(2)
                }
            }
            StatRow(label: "Boyut", value: node.size.readableBytes)
            StatRow(label: "Yol", value: (node.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
            if let m = node.modified { StatRow(label: "Değiştirilme", value: Self.date.string(from: m)) }
            if let a = node.accessed { StatRow(label: "Son açılma", value: Self.date.string(from: a)) }
            if node.isDirectory {
                let kids = (node.sortedChildren ?? []).filter { showSystem || !DiskView.isSystem($0.url) }
                if !kids.isEmpty {
                    Text("İçindekiler (en büyük \(min(kids.count, 8)))").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                    ForEach(kids.prefix(8)) { kid in
                        Button {
                            if kid.isDirectory { enter(kid) } else { NSWorkspace.shared.activateFileViewerSelecting([kid.url]) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: kid.isDirectory ? "folder.fill" : "doc").foregroundStyle(kid.isDirectory ? Color.accentColor : .secondary).font(.caption)
                                Text(kid.name).lineLimit(1).font(.callout)
                                Spacer()
                                Text(kid.size.readableBytes).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                Image(systemName: kid.isDirectory ? "chevron.right" : "magnifyingglass").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 3).padding(.horizontal, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.04)))
                    }
                }
            }
            Spacer()
            HStack {
                if node.isDirectory && !isCurrent { Button("İçine gir") { enter(node) } }
                Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
                if !isCurrent { Button("Çöp'e taşı") { trash(node) } }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .animation(.easeInOut(duration: 0.2), value: node.id)
    }
}

enum FileIcons {
    static var cache: [String: NSImage] = [:]
    static func icon(for url: URL) -> NSImage {
        let key = url.pathExtension.lowercased()
        if let i = cache[key] { return i }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        i.size = NSSize(width: 32, height: 32)
        cache[key] = i
        return i
    }
    static let date: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; f.locale = Locale(identifier: "tr_TR"); return f }()
}

/// Dosya listesi: simge, ad, klasör, boyut çubuğu, tarih; tür filtresi ve sıralama.
struct FileListView<Extra: View>: View {
    let title: String
    let files: [DiskFile]
    @Binding var selection: Set<UUID>
    let scanner: DiskScanner
    @ViewBuilder let extra: Extra
    @State private var kind: FileKind?
    @State private var sort = 0

    init(title: String, files: [DiskFile], selection: Binding<Set<UUID>>, scanner: DiskScanner, @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.title = title; self.files = files; _selection = selection; self.scanner = scanner; self.extra = extra()
    }

    static func icon(for url: URL) -> NSImage { FileIcons.icon(for: url) }

    private var shown: [DiskFile] {
        var list = kind.map { k in files.filter { $0.kind == k } } ?? files
        switch sort {
        case 1: list.sort { ($0.accessed ?? $0.modified ?? .distantPast) < ($1.accessed ?? $1.modified ?? .distantPast) }
        case 2: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default: list.sort { $0.size > $1.size }
        }
        return list
    }
    private var kindsPresent: [FileKind] { FileKind.allCases.filter { k in files.contains { $0.kind == k } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                extra
                Spacer()
                Picker("Sırala", selection: $sort) { Text("Boyut").tag(0); Text("Tarih").tag(1); Text("Ad").tag(2) }.frame(width: 150)
            }
            if kindsPresent.count > 1 {
                HStack(spacing: 6) {
                    chip("Tümü", nil)
                    ForEach(kindsPresent) { k in chip(k.rawValue, k) }
                }
            }
            let list = shown
            let top = Double(list.first?.size ?? 1)
            Text("\(list.count) dosya · \(list.map(\.size).reduce(0, +).readableBytes)").font(.caption).foregroundStyle(.secondary)
            List(list, selection: $selection) { f in
                HStack(spacing: 10) {
                    Image(nsImage: Self.icon(for: f.url)).resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.name).lineLimit(1)
                        Text(f.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.35))
                        .frame(width: max(2, 120 * Double(f.size) / top), height: 8)
                        .frame(width: 120, alignment: .leading)
                    Text(f.size.readableBytes).monospacedDigit().frame(width: 76, alignment: .trailing)
                    Text((f.accessed ?? f.modified).map { FileIcons.date.string(from: $0) } ?? "—").font(.caption).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                }
                .padding(.vertical, 2)
                .tag(f.id)
                .contextMenu {
                    Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                    Button("Aç") { NSWorkspace.shared.open(f.url) }
                    Divider()
                    Button("Çöp'e taşı") { _ = scanner.remove([f.url], permanently: false); selection.remove(f.id) }
                }
            }
        }
    }

    private func chip(_ label: String, _ k: FileKind?) -> some View {
        Button {
            kind = k
        } label: {
            HStack(spacing: 4) {
                if let k { Image(systemName: k.icon).font(.caption) }
                Text(label).font(.callout)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(kind == k ? Color.accentColor : Color.primary.opacity(0.08)))
            .foregroundStyle(kind == k ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

/// Kare benzeri dikdörtgenlerle (squarified) alan haritası.
struct TreemapView: View {
    let nodes: [DiskNode]
    let total: UInt64
    @Binding var selection: Set<UUID>
    let enter: (DiskNode) -> Void

    static let palette: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .yellow, .indigo, .mint, .red, .cyan, .brown]

    static func color(for node: DiskNode, in siblings: [DiskNode]) -> Color {
        guard node.isDirectory else { return Color.gray.opacity(0.55) }
        let index = siblings.filter(\.isDirectory).firstIndex { $0 === node } ?? 0
        return palette[index % palette.count]
    }

    struct Tile: Identifiable { let id: UUID; let node: DiskNode; let rect: CGRect }

    /// Squarified treemap: sıra sıra yerleştirir, en-boy oranını kareye yaklaştırır.
    static func layout(_ nodes: [DiskNode], in bounds: CGRect) -> [Tile] {
        let items = nodes.filter { $0.size > 0 }.sorted { $0.size > $1.size }
        let sum = Double(items.map(\.size).reduce(0, +))
        guard sum > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        var tiles: [Tile] = []
        var rect = bounds
        var row: [DiskNode] = []
        let scale = bounds.width * bounds.height / sum
        func area(_ n: DiskNode) -> Double { Double(n.size) * scale }
        func worst(_ row: [DiskNode], _ side: Double) -> Double {
            let s = row.map(area).reduce(0, +)
            guard s > 0, side > 0 else { return .infinity }
            let mx = row.map(area).max() ?? 0, mn = row.map(area).min() ?? 0
            return max(side * side * mx / (s * s), s * s / (side * side * mn))
        }
        func place(_ row: [DiskNode]) {
            let s = row.map(area).reduce(0, +)
            let horizontal = rect.width >= rect.height   // dikey şerit
            if horizontal {
                let w = s / Double(rect.height)
                var y = rect.minY
                for n in row {
                    let h = area(n) / w
                    tiles.append(Tile(id: n.id, node: n, rect: CGRect(x: rect.minX, y: y, width: w, height: h)))
                    y += h
                }
                rect = CGRect(x: rect.minX + w, y: rect.minY, width: rect.width - w, height: rect.height)
            } else {
                let h = s / Double(rect.width)
                var x = rect.minX
                for n in row {
                    let w = area(n) / h
                    tiles.append(Tile(id: n.id, node: n, rect: CGRect(x: x, y: rect.minY, width: w, height: h)))
                    x += w
                }
                rect = CGRect(x: rect.minX, y: rect.minY + h, width: rect.width, height: rect.height - h)
            }
        }
        for n in items {
            let side = Double(min(rect.width, rect.height))
            if row.isEmpty || worst(row + [n], side) <= worst(row, side) {
                row.append(n)
            } else {
                place(row)
                row = [n]
            }
        }
        if !row.isEmpty { place(row) }
        return tiles
    }

    var body: some View {
        GeometryReader { geo in
            let tiles = Self.layout(nodes, in: CGRect(origin: .zero, size: geo.size).insetBy(dx: 2, dy: 2))
            // Kutular tüm alanı kaplayan bir ZStack içinde "position" ile yerleşir: ZStack en büyük
            // kutu kadar sanılıp diğerleri tıklama alamasın diye çerçeve açıkça tam boyut verilir.
            ZStack {
                ForEach(tiles) { tile in
                    let selected = selection.contains(tile.id)
                    let color = Self.color(for: tile.node, in: nodes)
                    let w = max(1, tile.rect.width - 2), h = max(1, tile.rect.height - 2)
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color.opacity(selected ? 0.95 : 0.7))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Color.primary : Color.black.opacity(0.25), lineWidth: selected ? 2 : 1))
                        if w > 56, h > 30 {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(tile.node.name).font(.caption.weight(.semibold)).lineLimit(2)
                                Text("\(tile.node.size.readableBytes) · %\(Int((Double(tile.node.size) / Double(total) * 100).rounded()))").font(.caption2)
                                if selected, tile.node.isDirectory, h > 52 { Text("tekrar tıkla: içine gir").font(.caption2).opacity(0.85) }
                            }
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 1)
                            .padding(4)
                        }
                    }
                    .frame(width: w, height: h)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selected, tile.node.isDirectory { enter(tile.node) } else { selection = [tile.id] }
                    }
                    .position(x: tile.rect.midX, y: tile.rect.midY)
                    .help(tile.node.isDirectory ? "\(tile.node.name) · \(tile.node.size.readableBytes)\nTıkla: seç · Tekrar tıkla: içine gir" : "\(tile.node.name) · \(tile.node.size.readableBytes)")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeInOut(duration: 0.2), value: selection)
        }
    }
}
