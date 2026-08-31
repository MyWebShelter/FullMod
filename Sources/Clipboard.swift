// Pano: pano geçmişi (eski "Pano" uygulamasından FullMod'a taşındı). Yerel, ağsız.
//  - ⌘⌥V: sekmeli, aramalı geçmiş penceresi. Ok tuşları, Enter yapıştırır, Esc kapatır, ⌘⌫ siler.
//  - Bitwarden gibi "gizli" (ConcealedType) işaretli kopyalar ve hariç tutulan uygulamalar kaydedilmez.
//  - Kayıt: ~/Library/Application Support/Pano/gecmis.json (+ resimler .png), ayar: ayar.json
import AppKit
import Carbon.HIToolbox
import CryptoKit

// MARK: - Veri

struct Item: Codable {
    var id: String
    var ts: Double
    var kind: String        // "text" | "image"
    var text: String        // metin; resimde etiket
    var file: String?       // resim dosyasi
    var app: String?        // kopyalanan uygulama
    var hash: String
    var w: Int?             // resim genisligi / yuksekligi (piksel)
    var h: Int?
    var pinned: Bool?       // sabitlenmis: sinir asilinca atilmaz, listede ustte
    var src: String?        // ekran goruntusu dosyasinin yolu (varsa)
}

/// Sekme siniflari: listeyi ayirmak icin.
enum Category: Int, CaseIterable {
    case all, text, link, image, file
    var title: String {
        switch self {
        case .all: return "Tümü"
        case .text: return "Metin"
        case .link: return "Bağlantılar"
        case .image: return "Resimler"
        case .file: return "Dosyalar"
        }
    }
    static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    static func of(_ it: Item) -> Category {
        if it.kind == "image" { return .image }
        let t = it.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = t.split(separator: "\n").map(String.init)
        if !lines.isEmpty, lines.allSatisfy({ $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }) { return .file }
        if t.count < 2048, !t.contains(where: { $0.isWhitespace }),
           let m = detector?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), m.range.length == (t as NSString).length {
            return .link
        }
        return .text
    }
}

struct Config: Codable {
    var maxItems: Int = 200
    var excludedApps: [String] = ["com.bitwarden.desktop"]
}

final class Store: ObservableObject {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Pano", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private(set) var items: [Item] = []
    var config = Config()
    private let histFile = Store.dir.appendingPathComponent("gecmis.json")
    let confFile = Store.dir.appendingPathComponent("ayar.json")

    init() {
        if let d = try? Data(contentsOf: histFile), let a = try? JSONDecoder().decode([Item].self, from: d) { items = a }
        if let d = try? Data(contentsOf: confFile), let c = try? JSONDecoder().decode(Config.self, from: d) { config = c } else { saveConfig() }
    }
    func saveConfig() {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(config).write(to: confFile, options: .atomic)
    }
    /// Her değişiklikte diske yazılır ve gözlemleyen görünümlere haber verilir.
    private func save() {
        objectWillChange.send()
        try? JSONEncoder().encode(items).write(to: histFile, options: .atomic)
    }

    /// Küçük resimler (72 px) bir kez üretilip tutulur; pencere ve panel aynı önbelleği kullanır.
    private var thumbs: [String: NSImage] = [:]
    func thumbnail(for it: Item) -> NSImage? {
        let key = it.file ?? it.hash
        if let t = thumbs[key] { return t }
        var img: NSImage?
        if it.kind == "image", let u = fileURL(it) { img = NSImage(contentsOf: u) }
        else {
            let first = String(it.text.split(separator: "\n").first ?? "")
            let ext = (first as NSString).pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "gif", "heic", "tiff", "bmp", "webp"].contains(ext) { img = NSImage(contentsOfFile: first) }
            if img == nil { img = NSWorkspace.shared.icon(forFile: first) }
        }
        guard let src = img, src.size.width > 0 else { return nil }
        let side: CGFloat = 72
        let scale = min(side / src.size.width, side / src.size.height, 1)
        let size = NSSize(width: max(1, src.size.width * scale), height: max(1, src.size.height * scale))
        let out = NSImage(size: size)
        out.lockFocus(); src.draw(in: NSRect(origin: .zero, size: size)); out.unlockFocus()
        thumbs[key] = out
        return out
    }

    func index(of hash: String) -> Int? { items.firstIndex { $0.hash == hash } }
    func bump(_ hash: String) {
        guard let i = index(of: hash) else { return }
        var it = items.remove(at: i); it.ts = Date().timeIntervalSince1970
        items.insert(it, at: 0); save()
    }
    func add(_ item: Item) {
        items.insert(item, at: 0)
        trim()
    }
    /// Siniri asan en eski (sabitlenmemis) kayitlari (resim dosyalariyla birlikte) atar.
    func trim() {
        while items.count > max(config.maxItems, 1),
              let index = items.lastIndex(where: { $0.pinned != true }) {
            deleteFile(items.remove(at: index))
        }
        save()
    }
    func togglePin(hash: String) {
        guard let i = index(of: hash) else { return }
        items[i].pinned = items[i].pinned == true ? nil : true
        save()
    }
    var pinnedItems: [Item] { items.filter { $0.pinned == true } }
    func fileURL(_ it: Item) -> URL? { it.file.map { Store.dir.appendingPathComponent($0) } }
    func remove(hash: String) { if let i = index(of: hash) { deleteFile(items.remove(at: i)); save() } }
    func clear() {
        // Sabitlenmisler kalir.
        items.filter { $0.pinned != true }.forEach(deleteFile)
        items = pinnedItems
        save()
    }
    private func deleteFile(_ it: Item) {
        if let f = it.file { thumbs[f] = nil; try? FileManager.default.removeItem(at: Store.dir.appendingPathComponent(f)) }
    }
}

// kısa günlük: ~/Library/Application Support/Pano/pano.log (sadece olaylar, içerik yazılmaz)
func panoLog(_ m: String) {
    let f = Store.dir.appendingPathComponent("pano.log")
    let line = "\(Date()) \(m)\n"
    if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? line.write(to: f, atomically: true, encoding: .utf8) }
}

func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

func oneLine(_ s: String, _ n: Int = 90) -> String {
    let t = s.replacingOccurrences(of: "\n", with: " ⏎ ").trimmingCharacters(in: .whitespacesAndNewlines)
    return t.count > n ? String(t.prefix(n)) + "…" : t
}

// MARK: - Pano izleme

final class Watcher {
    let store: Store
    private var last = NSPasteboard.general.changeCount
    private var timer: Timer?
    private var screenshotSource: DispatchSourceFileSystemObject?
    private var screenshotSeen = Set<String>()
    private var screenshotDir: URL?
    init(store: Store) { self.store = store }

    func start() {
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common); timer = t
        watchScreenshots()
    }

    /// Ekran görüntüleri (⌘⇧3 / ⌘⇧4) diske yazılır, panoya gelmez. Kayıt klasörünü izleyip
    /// yeni görüntüleri pano geçmişine resim olarak ekliyoruz.
    private func watchScreenshots() {
        var dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !custom.isEmpty {
            dir = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        screenshotDir = dir
        if let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) { screenshotSeen = Set(names) }
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            // Dosya yazımı bitsin diye kısa bir gecikme.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self?.scanScreenshots() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        screenshotSource = source
    }

    private func scanScreenshots() {
        guard let dir = screenshotDir,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names where !screenshotSeen.contains(name) {
            screenshotSeen.insert(name)
            let lower = name.lowercased()
            guard lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".heic"),
                  lower.contains("ekran") || lower.contains("screen") else { continue }
            let url = dir.appendingPathComponent(name)
            guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            addImage(png, text: "", app: "Ekran görüntüsü", src: url.path)
        }
    }

    private func check() {
        let pb = NSPasteboard.general
        guard pb.changeCount != last else { return }
        last = pb.changeCount
        let types = pb.types ?? []
        // parola yoneticileri ve gecici panolar: kaydetme
        let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
            .map { NSPasteboard.PasteboardType($0) }
        if types.contains(where: { secret.contains($0) }) { return }
        let front = NSWorkspace.shared.frontmostApplication
        if let b = front?.bundleIdentifier, store.config.excludedApps.contains(b) { return }
        let appName = front?.localizedName

        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty, urls.allSatisfy({ $0.isFileURL }) {
            addText(urls.map { $0.path }.joined(separator: "\n"), app: appName); return
        }
        // Resim varsa resim olarak kaydet; yanindaki metni (ornegin resmin adresi ya da tablo metni)
        // de sakla ki aramada bulunsun ve yapistirinca ikisi birden gitsin.
        if let png = pb.data(forType: .png)
            ?? pb.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            addImage(png, text: pb.string(forType: .string) ?? "", app: appName); return
        }
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addText(s, app: appName)
        }
    }

    private func addText(_ s: String, app: String?) {
        let h = sha(Data(s.utf8))
        if store.index(of: h) != nil { store.bump(h); return }
        store.add(Item(id: UUID().uuidString, ts: Date().timeIntervalSince1970, kind: "text", text: s, file: nil, app: app, hash: h))
    }

    private func addImage(_ png: Data, text: String, app: String?, src: String? = nil) {
        let h = sha(png)
        if store.index(of: h) != nil { store.bump(h); return }
        let name = UUID().uuidString + ".png"
        guard (try? png.write(to: Store.dir.appendingPathComponent(name), options: .atomic)) != nil else { return }
        let rep = NSBitmapImageRep(data: png)
        store.add(Item(id: UUID().uuidString, ts: Date().timeIntervalSince1970, kind: "image",
                       text: text.trimmingCharacters(in: .whitespacesAndNewlines), file: name, app: app, hash: h,
                       w: rep?.pixelsWide, h: rep?.pixelsHigh, pinned: nil, src: src))
    }
}

// MARK: - Kisayol (Carbon, erisilebilirlik izni istemez)

final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    let action: () -> Void
    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            if let u = userData { Unmanaged<HotKey>.fromOpaque(u).takeUnretainedValue().action() }
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x50414E4F), id: 1)   // "PANO"
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}

// MARK: - Gecmis penceresi

/// Bir satir: solda kucuk resim ya da simge, sagda baslik + alt bilgi.
final class RowView: NSTableCellView {
    let thumb = NSImageView()
    let title = NSTextField(labelWithString: "")
    let sub = NSTextField(labelWithString: "")
    static let height: CGFloat = 48

    override init(frame: NSRect) {
        super.init(frame: frame)
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true; thumb.layer?.cornerRadius = 5; thumb.layer?.masksToBounds = true
        title.font = NSFont.systemFont(ofSize: 13); title.lineBreakMode = .byTruncatingTail; title.maximumNumberOfLines = 1
        sub.font = NSFont.systemFont(ofSize: 11); sub.textColor = .secondaryLabelColor; sub.lineBreakMode = .byTruncatingTail
        [thumb, title, sub].forEach { $0.autoresizingMask = [.width]; addSubview($0) }
    }
    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); place() }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); place() }
    private func place() {
        let h = bounds.height, w = bounds.width
        thumb.frame = NSRect(x: 8, y: (h - 36) / 2, width: 36, height: 36)
        title.frame = NSRect(x: 54, y: h - 8 - 17, width: w - 62, height: 17)
        sub.frame = NSRect(x: 54, y: 7, width: w - 62, height: 14)
    }
}

final class Popup: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    let store: Store
    var onChoose: ((Item) -> Void)?
    var onCopyOnly: ((Item) -> Void)?
    private let search = NSSearchField()
    private let tabs = NSSegmentedControl(labels: Category.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let count = NSTextField(labelWithString: "")
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let hint = NSTextField(labelWithString: "↑↓ seç · Enter yapıştır · ⌘⌫ sil · ⌘1–5 sekme · Esc kapat")
    private let clearButton = NSButton(title: "Temizle", target: nil, action: nil)
    private let empty = NSTextField(labelWithString: "Burada bir şey yok")
    private var filtered: [Item] = []
    private var category: Category = .all
    private var confirmClearUntil: Date?
    private let fmtTime: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
    private let fmtDay: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"; f.locale = Locale(identifier: "tr_TR"); return f }()

    init(store: Store) {
        self.store = store
        let W: CGFloat = 640, H: CGFloat = 480
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Pano"; titleVisibility = .hidden; titlebarAppearsTransparent = true
        isFloatingPanel = true; level = .floating; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        minSize = NSSize(width: 420, height: 260)
        setFrameAutosaveName("PanoPencere")

        // Arka plan: hafif bulanik, sistem gorunumune uyar.
        let root = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        root.material = .underWindowBackground; root.blendingMode = .behindWindow; root.state = .active
        root.autoresizingMask = [.width, .height]

        // Sol üstteki kapatma düğmesi arama kutusuna binmesin: kutu düğmenin sağından başlar,
        // küçültme/büyütme düğmeleri gizli (Esc ya da dışarı tıklama da kapatır).
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        search.placeholderString = "Ara…"; search.delegate = self
        search.frame = NSRect(x: 40, y: H - 12 - 28, width: W - 40 - 14, height: 28)
        search.autoresizingMask = [.width, .minYMargin]
        root.addSubview(search)

        tabs.target = self; tabs.action = #selector(tabChanged)
        tabs.selectedSegment = 0; tabs.segmentStyle = .automatic
        tabs.sizeToFit()
        tabs.frame = NSRect(x: 14, y: H - 14 - 30 - 10 - 24, width: tabs.frame.width, height: 24)
        tabs.autoresizingMask = [.minYMargin]
        root.addSubview(tabs)

        count.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular); count.textColor = .secondaryLabelColor
        count.alignment = .right
        count.frame = NSRect(x: W - 14 - 120, y: H - 14 - 30 - 10 - 20, width: 120, height: 16)
        count.autoresizingMask = [.minXMargin, .minYMargin]
        root.addSubview(count)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        col.width = W - 28 - 20; col.minWidth = 100
        table.addTableColumn(col); table.headerView = nil
        table.dataSource = self; table.delegate = self
        table.rowHeight = RowView.height
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.target = self; table.action = #selector(chooseSelected); table.doubleAction = #selector(chooseSelected)   // tek tik yeter
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let menu = NSMenu(); menu.delegate = self; table.menu = menu

        let top = H - 14 - 30 - 10 - 24 - 10
        scroll.frame = NSRect(x: 14, y: 44, width: W - 28, height: top - 44)
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.autoresizingMask = [.width, .height]
        root.addSubview(scroll)

        empty.font = NSFont.systemFont(ofSize: 13); empty.textColor = .tertiaryLabelColor; empty.alignment = .center
        empty.frame = NSRect(x: 0, y: H / 2, width: W, height: 20); empty.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        empty.isHidden = true
        root.addSubview(empty)

        hint.frame = NSRect(x: 14, y: 14, width: W - 140, height: 16)
        hint.font = NSFont.systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor
        hint.autoresizingMask = [.width, .maxYMargin]
        root.addSubview(hint)

        clearButton.target = self; clearButton.action = #selector(clearPressed)
        clearButton.bezelStyle = .rounded; clearButton.controlSize = .small
        clearButton.font = NSFont.systemFont(ofSize: 11)
        clearButton.frame = NSRect(x: W - 14 - 110, y: 10, width: 110, height: 24)
        clearButton.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(clearButton)

        contentView = root
    }

    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); close() }

    func show() {
        search.stringValue = ""
        confirmClearUntil = nil
        reload()
        if frameAutosaveName.isEmpty || !setFrameUsingName("PanoPencere"), let screen = NSScreen.main {
            let r = screen.visibleFrame
            setFrameOrigin(NSPoint(x: r.midX - frame.width / 2, y: r.midY - frame.height / 2 + 60))
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(search)
    }

    func reload() {
        let q = search.stringValue.lowercased()
        filtered = store.items.filter { it in
            (category == .all || Category.of(it) == category)
            && (q.isEmpty || it.text.lowercased().contains(q) || (it.app ?? "").lowercased().contains(q))
        }
        // Sabitlenmişler en üstte.
        filtered = filtered.filter { $0.pinned == true } + filtered.filter { $0.pinned != true }
        table.sizeLastColumnToFit()
        table.reloadData()
        empty.isHidden = !filtered.isEmpty
        empty.stringValue = store.items.isEmpty ? "Henüz bir şey kopyalanmadı" : q.isEmpty ? "Bu sekmede kayıt yok" : "Eşleşen kayıt yok"
        count.stringValue = category == .all ? "\(store.items.count) / \(store.config.maxItems)" : "\(filtered.count) · toplam \(store.items.count) / \(store.config.maxItems)"
        updateClearButton()
        if !filtered.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false); table.scrollRowToVisible(0) }
    }

    private func updateClearButton() {
        if let until = confirmClearUntil, until > Date() {
            clearButton.title = "Hepsini sil (\(store.items.count))"; clearButton.contentTintColor = .systemRed
        } else {
            confirmClearUntil = nil
            clearButton.title = "Temizle"; clearButton.contentTintColor = nil
        }
        clearButton.isEnabled = !store.items.isEmpty
    }

    /// Iki adimli temizleme: ilk tik onay ister, 4 saniye icinde ikinci tik siler. Pencere kapanmaz.
    @objc private func clearPressed() {
        if let until = confirmClearUntil, until > Date() {
            store.clear(); confirmClearUntil = nil; reload(); return
        }
        confirmClearUntil = Date().addingTimeInterval(4); updateClearButton()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in self?.updateClearButton() }
    }

    @objc private func tabChanged() { setCategory(Category(rawValue: tabs.selectedSegment) ?? .all) }
    private func setCategory(_ c: Category) { category = c; tabs.selectedSegment = c.rawValue; reload() }

    func controlTextDidChange(_ n: Notification) { reload() }

    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown {
            let cmd = e.modifierFlags.contains(.command)
            switch e.keyCode {
            case 125: move(1); return
            case 126: move(-1); return
            case 36, 76: chooseSelected(); return
            case 53: close(); return
            case 51 where cmd: deleteSelected(); return
            case 18...23 where cmd:                                   // ⌘1–5
                let n = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4][Int(e.keyCode)] ?? 0
                if n < Category.allCases.count { setCategory(Category(rawValue: n)!) }; return
            default: break
            }
        }
        super.sendEvent(e)
    }

    private func move(_ d: Int) {
        guard !filtered.isEmpty else { return }
        let r = min(max(table.selectedRow + d, 0), filtered.count - 1)
        table.selectRowIndexes([r], byExtendingSelection: false); table.scrollRowToVisible(r)
    }

    @objc private func chooseSelected() {
        let r = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard r >= 0, r < filtered.count else { return }
        let it = filtered[r]
        close()
        onChoose?(it)
    }

    private func deleteSelected() {
        let r = table.selectedRow
        guard r >= 0, r < filtered.count else { return }
        delete(filtered[r], keepRow: r)
    }

    private func delete(_ it: Item, keepRow r: Int) {
        store.remove(hash: it.hash)
        reload()
        if !filtered.isEmpty { let n = min(r, filtered.count - 1); table.selectRowIndexes([n], byExtendingSelection: false) }
    }

    // sag tik menusu
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let r = table.clickedRow
        guard r >= 0, r < filtered.count else { return }
        let it = filtered[r]
        menu.addItem(withTitle: "Yapıştır", action: #selector(chooseSelected), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Sadece panoya al", action: #selector(ctxCopy), keyEquivalent: "").target = self
        menu.addItem(withTitle: it.pinned == true ? "Sabitlemeyi kaldır" : "Sabitle", action: #selector(ctxPin), keyEquivalent: "").target = self
        if it.kind == "image" || Category.of(it) == .file {
            menu.addItem(withTitle: "Finder'da göster", action: #selector(ctxReveal), keyEquivalent: "").target = self
        }
        if it.kind == "image" {
            menu.addItem(withTitle: "Resmi aç", action: #selector(ctxOpen), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sil", action: #selector(ctxDelete), keyEquivalent: "").target = self
    }
    private var clicked: Item? { let r = table.clickedRow; return r >= 0 && r < filtered.count ? filtered[r] : nil }
    @objc private func ctxCopy() { if let it = clicked { onCopyOnly?(it) } }
    @objc private func ctxPin() { if let it = clicked { store.togglePin(hash: it.hash); reload() } }
    @objc private func ctxDelete() { if let it = clicked { delete(it, keepRow: table.clickedRow) } }
    @objc private func ctxReveal() {
        guard let it = clicked else { return }
        if it.kind == "image", let u = it.src.map({ URL(fileURLWithPath: $0) }) ?? store.fileURL(it) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        else { NSWorkspace.shared.activateFileViewerSelecting(it.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }) }
    }
    @objc private func ctxOpen() { if let it = clicked, let u = store.fileURL(it) { NSWorkspace.shared.open(u) } }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let it = filtered[row]
        let cell = (tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("row"), owner: nil) as? RowView)
            ?? { let v = RowView(frame: .zero); v.identifier = NSUserInterfaceItemIdentifier("row"); return v }()
        let d = Date(timeIntervalSince1970: it.ts)
        let when = Calendar.current.isDateInToday(d) ? fmtTime.string(from: d) : fmtDay.string(from: d)
        var info: [String] = []
        if let a = it.app, !a.isEmpty { info.append(a) }
        info.append(when)
        let cat = Category.of(it)
        switch cat {
        case .image:
            cell.title.stringValue = it.text.isEmpty ? (it.src != nil ? "Ekran görüntüsü" : "Resim") : oneLine(it.text)
            if let w = it.w, let h = it.h { info.insert("\(w)×\(h)", at: 0) }
            cell.thumb.image = store.thumbnail(for: it); cell.thumb.contentTintColor = nil
        case .file:
            let paths = it.text.split(separator: "\n").map(String.init)
            cell.title.stringValue = paths.count == 1 ? (paths[0] as NSString).lastPathComponent : "\(paths.count) öğe: " + paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            info.insert(paths.count == 1 ? ((paths[0] as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : "dosya", at: 0)
            cell.thumb.image = store.thumbnail(for: it); cell.thumb.contentTintColor = nil
        case .link:
            cell.title.stringValue = oneLine(it.text)
            info.insert("bağlantı", at: 0)
            cell.thumb.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil); cell.thumb.contentTintColor = .systemBlue
        default:
            cell.title.stringValue = oneLine(it.text, 140)
            let n = it.text.count; let l = it.text.split(separator: "\n", omittingEmptySubsequences: false).count
            info.insert(l > 1 ? "\(l) satır, \(n) karakter" : "\(n) karakter", at: 0)
            cell.thumb.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: nil); cell.thumb.contentTintColor = .secondaryLabelColor
        }
        if it.pinned == true { info.insert("📌", at: 0) }
        cell.sub.stringValue = info.joined(separator: " · ")
        cell.toolTip = it.kind == "image" ? nil : String(it.text.prefix(600))
        return cell
    }

}


// MARK: - Yönetici

/// Pano özelliğinin tamamı: izleme, kısayol, pencere, yapıştırma.
final class ClipboardManager {
    let store = Store()
    private(set) lazy var watcher = Watcher(store: store)
    private(set) lazy var popup = Popup(store: store)
    private var hotkey: HotKey?
    private var prevApp: NSRunningApplication?

    func start() {
        watcher.start()
        hotkey = HotKey(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            panoLog("kisayol basildi"); self?.togglePopup()
        }
        popup.onChoose = { [weak self] in self?.paste($0) }
        popup.onCopyOnly = { [weak self] in self?.putOnPasteboard($0) }
        panoLog("basladi (FullMod), erisilebilirlik izni: \(AXIsProcessTrusted())")
    }

    func togglePopup() {
        if popup.isVisible { popup.close(); return }
        prevApp = NSWorkspace.shared.frontmostApplication
        popup.show()
    }

    /// Menüden seçim: önce ön plandaki uygulama saklanır, sonra yapıştırılır.
    func pasteFromMenu(hash: String) {
        guard let i = store.index(of: hash) else { return }
        prevApp = NSWorkspace.shared.frontmostApplication
        paste(store.items[i])
    }

    /// Kaydı panoya koyar; resimlerde yanındaki metin de gider (kopyalandığı haliyle).
    func putOnPasteboard(_ it: Item) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if it.kind == "image", let u = store.fileURL(it), let d = try? Data(contentsOf: u) {
            pb.setData(d, forType: .png)
            if !it.text.isEmpty { pb.setString(it.text, forType: .string) }
        } else {
            pb.setString(it.text, forType: .string)
        }
        store.bump(it.hash)
    }

    func paste(_ it: Item) {
        putOnPasteboard(it)
        panoLog("secildi (\(it.kind)), izin: \(AXIsProcessTrusted()), hedef: \(prevApp?.localizedName ?? "yok")")
        // İzin yoksa panoya alındı, ⌘V kullanıcıda.
        guard AXIsProcessTrusted() else { return }
        prevApp?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Self.sendCmdV() }
    }

    static func sendCmdV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }
}
