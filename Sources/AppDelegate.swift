import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var items: [Module: ModuleItem] = [:]
    let settingsMenu = NSMenu()
    var timer: Timer?
    var snapshot = Snapshot()
    var battery: BatteryState?
    var cpu: CPUUsage?
    var memory: MemoryUsage?
    var gpu: GPUUsage?
    var network: NetworkThroughput?
    var disk: DiskUsage?
    var diskActivity: DiskActivity?
    var processes: [ProcessSample] = []
    var fps: Double?
    var history: [String: History] = [:]
    let edgeGlow = EdgeGlowController()
    let mouse = MouseTweaks()
    let clipboard = ClipboardManager()
    let metrics = Metrics()
    let launcher = Launcher()
    lazy var controlPanel = ControlPanel(metrics: metrics, clipboard: clipboard, launcher: launcher)

    /// Şarj çerçevesinin eşikleri ve renkleri.
    static let highCharge = 80
    static let lowCharge = 20
    static let highColor = NSColor(srgbRed: 0.16, green: 0.90, blue: 0.44, alpha: 1)
    static let lowColor = NSColor(srgbRed: 1.00, green: 0.24, blue: 0.27, alpha: 1)

    /// Menüden önizleme yapılırken çerçeve bu ana kadar yerinde kalır.
    var previewUntil: Date?

    let defaults = UserDefaults.standard
    var interval: TimeInterval {
        get { defaults.object(forKey: "interval") as? TimeInterval ?? 2 }
        set { defaults.set(newValue, forKey: "interval"); restartTimer() }
    }

    /// Menü çubuğunda gösterilen modüller. Eski "barFields" anahtarı korunur;
    /// bir kereye mahsus CPU, bellek, disk, ağ ve pil de eklenir (Stats'ın yerine geçsin).
    var enabledModules: Set<Module> {
        get {
            var set: Set<Module>
            if let stored = defaults.array(forKey: "barFields") as? [String] {
                set = Set(stored.compactMap(Module.init(rawValue:)))
            } else {
                switch defaults.string(forKey: "barStyle") {
                case "temperatureOnly": set = [.temperature]
                case "fanOnly": set = [.fan]
                default: set = [.temperature, .fan]
                }
            }
            if !defaults.bool(forKey: "modulesMigrated") {
                set.formUnion([.cpu, .memory, .disk, .network, .battery])
                defaults.set(true, forKey: "modulesMigrated")
                defaults.set(set.map(\.rawValue), forKey: "barFields")
            }
            return set
        }
        set {
            defaults.set(newValue.map(\.rawValue), forKey: "barFields")
            rebuildItems()
            refresh()
        }
    }

    /// Açıkken yük yükseldikçe değerler turuncuya, kırmızıya döner; kapalıyken tek renk.
    var colorful: Bool {
        get { defaults.object(forKey: "widgetColors") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "widgetColors"); refresh() }
    }

    var glowEnabled: Bool {
        get { defaults.object(forKey: "edgeGlow") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "edgeGlow"); refresh() }
    }
    /// Açıkken (varsayılan) yeşil yalnız fişteyken, kırmızı yalnız pildeyken gösterilir:
    /// yeşil "fişten çek", kırmızı "fişe tak" demek olduğu için tersi durumda anlamsız.
    var glowSmart: Bool {
        get { defaults.object(forKey: "edgeGlowSmart") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "edgeGlowSmart"); refresh() }
    }

    /// Seçili fan kademesi. Otomatik dışındaki kademeler her yenilemede
    /// yardımcıya tekrar bildirilir: hem watchdog beslenir hem uykudan
    /// dönüşte firmware'in sıfırladığı ayar geri konur.
    var fanMode: FanMode {
        get { FanMode(rawValue: defaults.string(forKey: "fanMode") ?? "") ?? .auto }
        set {
            defaults.set(newValue.rawValue, forKey: "fanMode")
            applyFanMode(force: true)
            refresh()
        }
    }
    /// Sıcaklığa göre kademeyi kendiliğinden seçen kural.
    var fanRule: FanRule {
        get { FanRule(rawValue: defaults.string(forKey: "fanRule") ?? "") ?? .off }
        set {
            defaults.set(newValue.rawValue, forKey: "fanRule")
            applyFanMode(force: true)
            refresh()
        }
    }
    /// Kuralın o an tuttuğu kademe. Ara bantta bunda kalınır (histerezis).
    var ruleStep: FanMode = .auto
    /// Yardımcıya en son bildirilen kademe; otomatiğe dönüş bir kez yollansın diye.
    var lastAppliedMode: FanMode?
    /// Son komut yardımcıya ulaşamadıysa menüde uyarı gösterilir.
    var fanCommandFailed = false
    /// İlk yenilemede kademe "otomatik" olsa bile bir kez bildirilir:
    /// önceki oturumdan kalmış bir manuel hedef varsa hemen bırakılsın.
    var didAnnounceFanMode = false

    // Uzantı dosyalarındaki bölümlerin kullandığı durum (uzantılara sakli özellik konamaz).
    var isMenuOpen = false
    var lastProcessRead = Date.distantPast
    /// Menü açıkken satırlar yerinde güncellenir; menü yeniden kurulmaz ki genişliği oynamasın.
    var summaryItems: [(item: NSMenuItem, label: String)] = []
    /// Değer sütununun nereye hizalanacağı. Her yenilemede içeriğe göre hesaplanır.
    var valueColumn: CGFloat = 150

    func applicationDidFinishLaunching(_ notification: Notification) {
        settingsMenu.delegate = self
        ControlPanel.installMainMenu()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openControlPanel),
                                                            name: Notification.Name("com.fullmod.openPanel"), object: nil)
        fullModLog("basladi")
        applyTheme()
        wireActions()
        rebuildItems()
        refresh()
        restartTimer()
        // Fare düzeltmeleri: izin yoksa ilk açılışta bir kez sorulur, listeye kendini ekler.
        if !MouseTweaks.isTrusted, !defaults.bool(forKey: "askedAccessibility") {
            defaults.set(true, forKey: "askedAccessibility")
            MouseTweaks.askPermission()
        }
        mouse.start()
        clipboard.start()
        ActivityRecorder.shared.start()
    }

    func restartTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        // Tolerans: sistem uyanmaları birleştirebilsin (güç tasarrufu), gecikme fark edilmez.
        timer.tolerance = interval * 0.25
        // .common → menü açıkken de güncellemeye devam etsin.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Menü çubuğu öğeleri

    /// Öğeler sağdan sola eklenir (yeni öğe hep sola düşer), o yüzden ters sırada.
    func rebuildItems() {
        for item in items.values { item.remove() }
        items = [:]
        let enabled = enabledModules
        for module in Module.allCases.reversed() where enabled.contains(module) {
            let item = ModuleItem(module: module)
            item.onClick = { [weak self] item, event in self?.handleClick(item, event: event) }
            item.onOpen = { [weak self] item in self?.willOpen(item) }
            item.panel.onGear = { [weak self] button in self?.showSettings(from: button) }
            item.panel.onFanMode = { [weak self] index in
                guard FanMode.allCases.indices.contains(index) else { return }
                self?.fanMode = FanMode.allCases[index]
            }
            items[module] = item
        }
    }

    func handleClick(_ item: ModuleItem, event: NSEvent?) {
        if event?.type == .rightMouseUp {
            // Sağ tık: ayar menüsü. Menü geçici olarak öğeye takılır, kapanınca sökülür.
            for other in items.values where other.popover.isShown { other.popover.performClose(nil) }
            item.statusItem.menu = settingsMenu
            item.statusItem.button?.performClick(nil)
            return
        }
        for other in items.values where other !== item && other.popover.isShown {
            other.popover.performClose(nil)
        }
        if item.module == .clipboard { clipboard.togglePopup(); return }
        item.togglePopover()
    }

    /// Popover açılmadan önce içerik güncel olsun; süreç listesi de hemen örneklensin.
    func willOpen(_ item: ModuleItem) {
        if item.module == .cpu || item.module == .memory { processes = ProcessReader.shared.read() }
        item.render(model(for: item.module))
    }

    func showSettings(from button: NSButton) {
        settingsMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    func refresh() {
        // Menü çubuğu için yalnız çip sensörleri; bir panel açıksa özet; sıcaklık paneli
        // ya da menü ("Tüm sensörler") açıksa hepsi.
        let anyPanel = items.values.contains { $0.popover.isShown }
        let detail: SensorReader.Detail = (items[.temperature]?.popover.isShown == true || isMenuOpen) ? .all
            : anyPanel ? .summary : .headline
        snapshot = SensorReader.shared.read(detail)
        battery = Battery.read()
        cpu = SystemLoad.shared.cpu()
        memory = SystemLoad.shared.memory()
        gpu = GPUReader.shared.read()
        network = NetworkReader.shared.read()
        disk = DiskReader.shared.usage()
        diskActivity = DiskReader.shared.activity()
        if items[.fps] != nil {
            if !FPSMeter.shared.isRunning, !FPSMeter.shared.hasScreenAccess, !defaults.bool(forKey: "askedScreenCapture") {
                defaults.set(true, forKey: "askedScreenCapture")
                FPSMeter.shared.requestScreenAccess()
            }
            FPSMeter.shared.start()
        } else {
            FPSMeter.shared.stop()
        }
        fps = FPSMeter.shared.read()
        if controlPanel.isVisible, metrics.visibleSection == .memory {
            // Süreç adı/simgesi çözmek pahalı: yalnız Bellek bölümü açıkken ve 6 saniyede bir.
            if Date().timeIntervalSince(lastProcessRead) >= 6 {
                processes = ProcessReader.shared.read(top: 150)
                lastProcessRead = Date()
            }
        } else if items[.cpu]?.popover.isShown == true || items[.memory]?.popover.isShown == true {
            processes = ProcessReader.shared.read()
        }
        recordHistory()
        applyFanMode(force: !didAnnounceFanMode)
        didAnnounceFanMode = true
        updateWidgets()
        for item in items.values where item.popover.isShown {
            item.render(model(for: item.module))
        }
        updateEdgeGlow()
        if isMenuOpen { updateSummaryRows() }
        if controlPanel.isVisible { publishMetrics() }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        isMenuOpen = true
        refresh()
        rebuildMenu()
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        // Sağ tıkla takılan menüyü sök; yoksa sol tık popover yerine menüyü açar.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for item in self.items.values { item.statusItem.menu = nil }
        }
    }
}
