import AppKit

/// Menü çubuğunda gösterilebilecek alanlar. Her biri bağımsız açılıp kapanır.
enum BarField: String, CaseIterable {
    case temperature
    case fan
    case cpu
    case memory
    case gpu
    case network

    var title: String {
        switch self {
        case .temperature: return "Sıcaklık"
        case .fan: return "Fan"
        case .cpu: return "CPU"
        case .memory: return "Bellek"
        case .gpu: return "GPU"
        case .network: return "Ağ"
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var snapshot = Snapshot()
    private var battery: BatteryState?
    private var cpu: CPUUsage?
    private var memory: MemoryUsage?
    private var gpu: GPUUsage?
    private var network: NetworkThroughput?
    private let edgeGlow = EdgeGlowController()

    /// Şarj çerçevesinin eşikleri ve renkleri.
    private static let highCharge = 80
    private static let lowCharge = 20
    private static let highColor = NSColor(srgbRed: 0.16, green: 0.90, blue: 0.44, alpha: 1)
    private static let lowColor = NSColor(srgbRed: 1.00, green: 0.24, blue: 0.27, alpha: 1)

    /// Menüden önizleme yapılırken çerçeve bu ana kadar yerinde kalır.
    private var previewUntil: Date?

    private let defaults = UserDefaults.standard
    private var interval: TimeInterval {
        get { defaults.object(forKey: "interval") as? TimeInterval ?? 2 }
        set { defaults.set(newValue, forKey: "interval"); restartTimer() }
    }
    private var barFields: Set<BarField> {
        get {
            if let stored = defaults.array(forKey: "barFields") as? [String] {
                return Set(stored.compactMap(BarField.init(rawValue:)))
            }
            // Eski "barStyle" ayarından bir kereye mahsus taşıma.
            switch defaults.string(forKey: "barStyle") {
            case "temperatureOnly": return [.temperature]
            case "fanOnly": return [.fan]
            default: return [.temperature, .fan]
            }
        }
        set {
            defaults.set(newValue.map(\.rawValue), forKey: "barFields")
            refresh()
        }
    }
    private var glowEnabled: Bool {
        get { defaults.object(forKey: "edgeGlow") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "edgeGlow"); refresh() }
    }
    /// Açıkken (varsayılan) yeşil yalnız fişteyken, kırmızı yalnız pildeyken gösterilir:
    /// yeşil "fişten çek", kırmızı "fişe tak" demek olduğu için tersi durumda anlamsız.
    /// Seçili fan kademesi. Otomatik dışındaki kademeler her yenilemede
    /// yardımcıya tekrar bildirilir: hem watchdog beslenir hem uykudan
    /// dönüşte firmware'in sıfırladığı ayar geri konur.
    private var fanMode: FanMode {
        get { FanMode(rawValue: defaults.string(forKey: "fanMode") ?? "") ?? .auto }
        set {
            defaults.set(newValue.rawValue, forKey: "fanMode")
            applyFanMode(force: true)
            refresh()
        }
    }
    /// Sıcaklığa göre kademeyi kendiliğinden seçen kural.
    private var fanRule: FanRule {
        get { FanRule(rawValue: defaults.string(forKey: "fanRule") ?? "") ?? .off }
        set {
            defaults.set(newValue.rawValue, forKey: "fanRule")
            applyFanMode(force: true)
            refresh()
        }
    }
    /// Kuralın o an tuttuğu kademe. Ara bantta bunda kalınır (histerezis).
    private var ruleStep: FanMode = .auto
    /// Yardımcıya en son bildirilen kademe; otomatiğe dönüş bir kez yollansın diye.
    private var lastAppliedMode: FanMode?

    /// Son komut yardımcıya ulaşamadıysa menüde uyarı gösterilir.
    private var fanCommandFailed = false
    /// İlk yenilemede kademe "otomatik" olsa bile bir kez bildirilir:
    /// önceki oturumdan kalmış bir manuel hedef varsa hemen bırakılsın.
    private var didAnnounceFanMode = false

    private var glowSmart: Bool {
        get { defaults.object(forKey: "edgeGlowSmart") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "edgeGlowSmart"); refresh() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "thermometer.medium",
                                          accessibilityDescription: "Sıcaklık")
        statusItem.button?.imagePosition = .imageLeading
        // İki satırlı gösterim için tek satır kilidi açılmalı.
        if let cell = statusItem.button?.cell as? NSButtonCell {
            cell.usesSingleLineMode = false
            cell.wraps = false
            cell.lineBreakMode = .byClipping
        }
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self

        refresh()
        restartTimer()
    }

    private func restartTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        // .common → menü açıkken de güncellemeye devam etsin.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refresh() {
        snapshot = SensorReader.shared.read()
        battery = Battery.read()
        cpu = SystemLoad.shared.cpu()
        memory = SystemLoad.shared.memory()
        gpu = GPUReader.shared.read()
        network = NetworkReader.shared.read()
        applyFanMode(force: !didAnnounceFanMode)
        didAnnounceFanMode = true
        updateBar()
        updateEdgeGlow()
        if statusItem.menu?.numberOfItems ?? 0 > 0 {
            rebuildMenu()
        }
    }

    // MARK: - Menü çubuğu

    private func updateBar() {
        let fields = barFields
        var parts: [(text: String, color: NSColor)] = []

        // allCases sırası korunur, böylece alanlar hep aynı yerde durur.
        for field in BarField.allCases where fields.contains(field) {
            switch field {
            case .temperature:
                if let temp = snapshot.headline {
                    parts.append(("\(Int(temp.rounded()))°", color(for: temp)))
                }
            case .fan:
                if let fan = snapshot.fans.first {
                    parts.append((fan.rpm < 1 ? "fan kapalı" : "\(Int(fan.rpm.rounded())) rpm",
                                  color(forFanLoad: fan.load)))
                }
            case .cpu:
                if let cpu { parts.append(("CPU %\(Int((cpu.busy * 100).rounded()))", .labelColor)) }
            case .memory:
                if let memory {
                    parts.append(("RAM \(memory.used.compactBytes)", color(for: memory.pressure)))
                }
            case .gpu:
                if let gpu { parts.append(("GPU %\(Int((gpu.device * 100).rounded()))", .labelColor)) }
            case .network:
                if let network {
                    parts.append(("↓\(network.download.compactSpeed) ↑\(network.upload.compactSpeed)",
                                  .labelColor))
                }
            }
        }

        // Üç ve daha fazla alan tek satıra sığmıyor: çentikli ekranlarda durum
        // öğesi tamamen gizleniyor. O yüzden iki satıra bölüp simgeyi kaldırıyoruz.
        let twoRows = parts.count > 2
        statusItem.button?.image = twoRows
            ? nil
            : NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: "Sıcaklık")

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = twoRows ? .center : .natural
        if twoRows {
            // Satırları menü çubuğu yüksekliğine sıkıştır.
            paragraph.maximumLineHeight = 10
            paragraph.minimumLineHeight = 10
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: twoRows ? 9 : NSFont.smallSystemFontSize,
                                                    weight: .regular)
        let title = NSMutableAttributedString()

        func append(_ text: String, _ color: NSColor) {
            title.append(NSAttributedString(string: text,
                                            attributes: [.font: font, .foregroundColor: color]))
        }

        if parts.isEmpty {
            append("—", .labelColor)
        } else {
            // İki satırda ilk yarı üstte, kalan altta; ayraçlar nötr renkte.
            let breakAfter = twoRows ? (parts.count + 1) / 2 : parts.count
            if !twoRows { append(" ", .labelColor) }
            for (index, part) in parts.enumerated() {
                if index == breakAfter {
                    append("\n", .labelColor)
                } else if index > 0 {
                    append(" · ", .secondaryLabelColor)
                }
                append(part.text, part.color)
            }
        }

        title.addAttribute(.paragraphStyle, value: paragraph,
                           range: NSRange(location: 0, length: title.length))
        statusItem.button?.attributedTitle = title
    }

    /// Sıcaklık rengi. Apple Silicon yük altında rahatça 85 °C görür, o yüzden
    /// turuncu 75'ten, kırmızı 90'dan başlıyor ki sürekli alarm vermesin.
    private func color(for temperature: Double?) -> NSColor {
        guard let temperature else { return .labelColor }
        switch temperature {
        case ..<75: return .labelColor
        case ..<90: return .systemOrange
        default: return .systemRed
        }
    }

    /// Fan rengi: eşikli değil, sürekli geçişli. Fan durduğunda metin rengi
    /// (açık temada siyah, koyuda beyaz), hızlandıkça maviye doğru süzülür.
    /// Devir sayısına değil aralıktaki konumuna bakıyoruz, çünkü 6550 rpm bir
    /// makinede tavan, başkasında orta olabilir.
    private func color(forFanLoad load: Double?) -> NSColor {
        guard let load else { return .labelColor }
        let amount = CGFloat(Swift.min(Swift.max(load, 0), 1))

        // Dinamik renk: temaya göre her seferinde yeniden çözülsün.
        return NSColor(name: nil) { appearance in
            var base = NSColor.black
            var tint = NSColor.systemBlue
            appearance.performAsCurrentDrawingAppearance {
                base = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
                tint = NSColor.systemBlue.usingColorSpace(.sRGB) ?? .systemBlue
            }
            func blend(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
                from + (to - from) * amount
            }
            return NSColor(srgbRed: blend(base.redComponent, tint.redComponent),
                           green: blend(base.greenComponent, tint.greenComponent),
                           blue: blend(base.blueComponent, tint.blueComponent),
                           alpha: 1)
        }
    }

    /// Şarj rengi: çerçevenin kullandığı eşiklerin ve renklerin aynısı,
    /// böylece menüdeki değer ile ekran kenarındaki parıltı hep aynı şeyi söyler.
    private func color(for battery: BatteryState) -> NSColor {
        if battery.percent >= Self.highCharge { return Self.highColor }
        if battery.percent <= Self.lowCharge { return Self.lowColor }
        return .labelColor
    }

    /// Bellek basıncı normal değilse değer renklensin.
    private func color(for pressure: MemoryUsage.Pressure) -> NSColor {
        switch pressure {
        case .normal: return .labelColor
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }

    // MARK: - Şarj çerçevesi

    private func updateEdgeGlow() {
        // Önizleme sürerken periyodik yenileme çerçeveyi kapatmasın.
        if let previewUntil, previewUntil > Date() { return }
        previewUntil = nil

        guard glowEnabled, let battery else { return edgeGlow.hide() }

        if battery.percent >= Self.highCharge, !glowSmart || battery.isPlugged {
            edgeGlow.show(Self.highColor)
        } else if battery.percent <= Self.lowCharge, !glowSmart || !battery.isPlugged {
            edgeGlow.show(Self.lowColor)
        } else {
            edgeGlow.hide()
        }
    }

    /// Eşikleri beklemeden çerçeveyi görmek için: birkaç saniyeliğine gösterir.
    private func preview(_ color: NSColor) {
        let duration: TimeInterval = 4
        previewUntil = Date().addingTimeInterval(duration)
        edgeGlow.show(color)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.previewUntil = nil
            self?.updateEdgeGlow()
        }
    }

    // MARK: - Fan kademesi

    /// Otomatik moddayken boşuna komut yollamayız; `force` menüden seçim
    /// yapıldığı anı işaretler, o zaman "auto" da bir kez gönderilir.
    /// Kural açıksa kademeyi sıcaklık belirler, değilse menüden seçilen geçerli.
    private func effectiveFanMode() -> FanMode {
        guard fanRule != .off, let temperature = snapshot.headline else { return fanMode }
        ruleStep = fanRule.mode(at: temperature, current: ruleStep)
        return ruleStep
    }

    private func applyFanMode(force: Bool = false) {
        let mode = effectiveFanMode()
        // Otomatikte watchdog beslemeye gerek yok; ama kademe otomatiğe *düştüyse*
        // bunu yardımcıya bir kez bildirmek gerekiyor.
        guard force || mode != .auto || lastAppliedMode != mode else { return }
        guard FanControl.isHelperInstalled else {
            fanCommandFailed = force
            return
        }
        lastAppliedMode = mode
        FanControl.apply(mode) { [weak self] reply in
            let ok = reply?.hasPrefix("ok") ?? false
            self?.fanCommandFailed = !ok
            // Başarısızsa bir sonraki turda yeniden denensin.
            if !ok { self?.lastAppliedMode = nil }
        }
    }

    /// Yardımcı kurulum/kaldırma betiğini yönetici yetkisiyle çalıştırır.
    private func runPrivileged(script: String, prompt: String) {
        guard let path = Bundle.main.resourcePath.map({ $0 + "/" + script }) else { return }
        let source = "do shell script \"\(path)\" with administrator privileges "
                   + "with prompt \"\(prompt)\""
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            DispatchQueue.main.async { [weak self] in
                self?.fanCommandFailed = false
                self?.refresh()
            }
        }
    }

    // MARK: - Açılır menü

    private func rebuildMenu() {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()

        // Satırları önce topla: sütun genişliği içeriğe göre hesaplanıyor,
        // böylece kısa etiketlerde kocaman boşluk kalmıyor.
        var sections: [(title: String, rows: [(String, String, NSColor)])] = []

        var temperatures: [(String, String, NSColor)] = []
        func addTemperature(_ label: String, _ value: Double?) {
            guard let value else { return }
            temperatures.append((label, String(format: "%.1f °C", value), color(for: value)))
        }
        addTemperature("Çip", snapshot.chip)
        addTemperature("Kart", snapshot.board)
        addTemperature("SSD", snapshot.ssd)
        addTemperature("Pil", snapshot.battery)
        if !temperatures.isEmpty { sections.append(("Sıcaklık", temperatures)) }

        var load: [(String, String, NSColor)] = []
        if let cpu { load.append(("CPU", "%\(Int((cpu.busy * 100).rounded()))", .labelColor)) }
        if let memory {
            load.append(("Bellek",
                         "\(memory.used.readableBytes) / \(memory.total.readableBytes)",
                         color(for: memory.pressure)))
        }
        if let gpu { load.append(("GPU", "%\(Int((gpu.device * 100).rounded()))", .labelColor)) }
        if let network {
            load.append(("Ağ", "↓\(network.download.compactSpeed)  ↑\(network.upload.compactSpeed)",
                         .labelColor))
        }
        if !load.isEmpty { sections.append(("Yük", load)) }

        var power: [(String, String, NSColor)] = []
        if let battery {
            var detail = "%\(battery.percent)"
            if battery.isCharging {
                detail += " şarjda"
            } else if battery.isPlugged {
                detail += " fişte"
            }
            power.append(("Şarj", detail, color(for: battery)))
        }
        if let watts = snapshot.systemPowerWatts {
            power.append(("Güç", String(format: "%.1f W", watts), .labelColor))
        }
        if snapshot.fans.isEmpty {
            power.append(("Fan",
                          SensorReader.shared.detectedFanCount == 0 ? "algılanmadı" : "okunamıyor",
                          .labelColor))
        } else {
            for fan in snapshot.fans {
                let name = snapshot.fans.count > 1 ? "Fan \(fan.index + 1)" : "Fan"
                power.append((name, fan.rpm < 1 ? "kapalı" : "\(Int(fan.rpm.rounded())) rpm",
                              color(forFanLoad: fan.load)))
            }
        }
        if !power.isEmpty { sections.append(("Güç ve fan", power)) }

        measureColumn(for: sections.flatMap(\.rows).map { ($0.0, $0.1) })

        for (index, section) in sections.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            menu.addItem(header(section.title))
            for (label, value, tint) in section.rows { menu.addItem(row(label, value, tint: tint)) }
        }

        menu.addItem(.separator())
        menu.addItem(detailsMenuItem())

        menu.addItem(.separator())
        addFanModeSection(to: menu)
        menu.addItem(.separator())

        // Tüm sensörler
        let allItem = NSMenuItem(title: "Tüm sensörler (\(snapshot.temperatures.count))", action: nil, keyEquivalent: "")
        let allMenu = NSMenu()
        for reading in snapshot.temperatures.sorted(by: { $0.celsius > $1.celsius }) {
            allMenu.addItem(row(reading.name, String(format: "%.1f °C", reading.celsius)))
        }
        if allMenu.numberOfItems == 0 {
            allMenu.addItem(row("Sensör bulunamadı", ""))
        }
        allItem.submenu = allMenu
        menu.addItem(allItem)

        // Güncelleme sıklığı
        let intervalItem = NSMenuItem(title: "Güncelleme sıklığı", action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu()
        for seconds in [1.0, 2.0, 5.0, 10.0] {
            let item = NSMenuItem(title: "\(Int(seconds)) saniye",
                                  action: #selector(setInterval(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = abs(interval - seconds) < 0.01 ? .on : .off
            intervalMenu.addItem(item)
        }
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        // Menü çubuğu görünümü
        let styleItem = NSMenuItem(title: "Menü çubuğunda", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        let fields = barFields
        for field in BarField.allCases {
            let item = NSMenuItem(title: field.title, action: #selector(toggleField(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = field.rawValue
            item.state = fields.contains(field) ? .on : .off
            styleMenu.addItem(item)
        }
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        // Şarj çerçevesi
        let glowItem = NSMenuItem(title: "Şarj çerçevesi", action: nil, keyEquivalent: "")
        let glowMenu = NSMenu()
        let onItem = NSMenuItem(title: "Açık (%\(Self.highCharge)+ yeşil, %\(Self.lowCharge)− kırmızı)",
                                action: #selector(toggleGlow),
                                keyEquivalent: "")
        onItem.target = self
        onItem.state = glowEnabled ? .on : .off
        glowMenu.addItem(onItem)

        let smartItem = NSMenuItem(title: "Fişten çekince yeşil, takınca kırmızı sönsün",
                                   action: #selector(toggleGlowSmart),
                                   keyEquivalent: "")
        smartItem.target = self
        smartItem.state = glowSmart ? .on : .off
        smartItem.isEnabled = glowEnabled
        glowMenu.addItem(smartItem)

        glowMenu.addItem(.separator())
        for (title, color) in [("Yeşili dene (4 sn)", Self.highColor),
                               ("Kırmızıyı dene (4 sn)", Self.lowColor)] {
            let item = NSMenuItem(title: title, action: #selector(previewGlow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = color
            glowMenu.addItem(item)
        }

        glowItem.submenu = glowMenu
        menu.addItem(glowItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "Girişte otomatik başlat",
                                   action: #selector(toggleLoginItem),
                                   keyEquivalent: "")
        loginItem.target = self
        loginItem.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(loginItem)

        let about = NSMenuItem(title: "FullMod hakkında", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let quit = NSMenuItem(title: "Çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    /// Otomatik / Orta / Tam güç kademeleri.
    private func addFanModeSection(to menu: NSMenu) {
        let header = NSMenuItem(title: "Fan kademesi", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let range = snapshot.fans.first.flatMap { fan -> (Double, Double)? in
            guard let min = fan.minRPM, let max = fan.maxRPM else { return nil }
            return (min, max)
        }
        let installed = FanControl.isHelperInstalled
        let rule = fanRule
        let ruleActive = rule != .off

        for mode in FanMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(setFanMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            // Kural açıkken işaret, kuralın seçtiği kademeyi gösterir.
            item.state = mode == (ruleActive ? ruleStep : fanMode) ? .on : .off
            item.isEnabled = installed && !ruleActive
            if let range, let target = mode.targetRPM(min: range.0, max: range.1) {
                item.title = "\(mode.title)  ·  \(Int(target.rounded())) rpm"
            }
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        // Sıcaklığa göre otomatik kural
        let ruleItem = NSMenuItem(title: "Sıcaklığa göre otomatik", action: nil, keyEquivalent: "")
        let ruleMenu = NSMenu()
        for option in FanRule.allCases {
            let item = NSMenuItem(title: option.title, action: #selector(setFanRule(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == rule ? .on : .off
            item.isEnabled = installed
            ruleMenu.addItem(item)
            if let detail = option.detail {
                ruleMenu.addItem(subtitle(detail))
            }
        }
        ruleItem.submenu = ruleMenu
        submenu.addItem(ruleItem)

        if ruleActive {
            var line = "kural şu an: \(ruleStep.title)"
            if let temperature = snapshot.headline {
                line += String(format: " (%.0f °C)", temperature)
            }
            submenu.addItem(subtitle(line))
        }

        submenu.addItem(.separator())

        if installed {
            if fanCommandFailed {
                submenu.addItem(subtitle("Yardımcı komutu kabul etmedi"))
            }
            let remove = NSMenuItem(title: "Fan kontrolünü kaldır…",
                                    action: #selector(uninstallHelper), keyEquivalent: "")
            remove.target = self
            submenu.addItem(remove)
        } else {
            submenu.addItem(subtitle("Fan kademesini değiştirmek için yardımcı gerekiyor"))
            let install = NSMenuItem(title: "Fan kontrolünü kur…",
                                     action: #selector(installHelper), keyEquivalent: "")
            install.target = self
            submenu.addItem(install)
        }

        header.submenu = submenu
        menu.addItem(header)
    }

    /// Değer sütununun nereye hizalanacağı. Her yenilemede içeriğe göre hesaplanır.
    private var valueColumn: CGFloat = 150

    private static let labelFont = NSFont.menuFont(ofSize: 0)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize,
                                                                    weight: .medium)

    /// En geniş etiket + sabit boşluk + en geniş değer.
    private func measureColumn(for rows: [(String, String)]) {
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        let labels = rows.map { width($0.0, Self.labelFont) }.max() ?? 0
        let values = rows.map { width($0.1, Self.valueFont) }.max() ?? 0
        valueColumn = ceil(labels + 26 + values)
    }

    /// Bölüm başlığı: küçük, soluk, tıklanamaz.
    private func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        item.isEnabled = false
        return item
    }

    /// Kırılımlar ana menüyü şişirmesin diye ayrı alt menüde.
    private func detailsMenuItem() -> NSMenuItem {
        // Başlık mı satır mı olduğunu tutan basit bir liste: önce toplanır,
        // sonra alt menünün kendi sütun genişliği hesaplanır.
        enum Entry {
            case header(String)
            case row(String, String, NSColor = .labelColor)
        }
        var entries: [Entry] = []

        if let cpu {
            entries.append(.header("CPU"))
            entries.append(.row("Kullanıcı", "%\(Int((cpu.user * 100).rounded()))"))
            entries.append(.row("Sistem", "%\(Int((cpu.system * 100).rounded()))"))
        }

        if let memory {
            entries.append(.header("Bellek"))
            entries.append(.row("Doluluk", "%\(Int((memory.ratio * 100).rounded()))"))
            entries.append(.row("Sıkıştırılmış", memory.compressed.readableBytes))
            entries.append(.row("Önbellek", memory.cached.readableBytes))
            entries.append(.row("Basınç", memory.pressure.title))
        }

        if let gpu {
            entries.append(.header("GPU"))
            entries.append(.row("Çizim", "%\(Int((gpu.renderer * 100).rounded()))"))
            entries.append(.row("Döşeme", "%\(Int((gpu.tiler * 100).rounded()))"))
            entries.append(.row("Bellek", gpu.memoryInUse.readableBytes))
        }

        if let network {
            entries.append(.header("Ağ"))
            entries.append(.row("İndirme", network.download.readableSpeed))
            entries.append(.row("Yükleme", network.upload.readableSpeed))
        }

        for fan in snapshot.fans {
            entries.append(.header(snapshot.fans.count > 1 ? "Fan \(fan.index + 1)" : "Fan"))
            if let min = fan.minRPM, let max = fan.maxRPM {
                entries.append(.row("Aralık", "\(Int(min))–\(Int(max)) rpm"))
            }
            if let target = fan.targetRPM, target > 0 {
                entries.append(.row("Hedef", "\(Int(target)) rpm"))
            }
            if let load = fan.load {
                entries.append(.row("Yük", "%\(Int((load * 100).rounded()))", color(forFanLoad: load)))
            }
        }

        let item = NSMenuItem(title: "Ayrıntılar", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        guard !entries.isEmpty else {
            submenu.addItem(row("Veri yok", ""))
            item.submenu = submenu
            return item
        }

        // Ana menünün sütun genişliğini bozmadan alt menüninkini kullan.
        let outerColumn = valueColumn
        defer { valueColumn = outerColumn }
        measureColumn(for: entries.compactMap {
            if case let .row(label, value, _) = $0 { return (label, value) }
            return nil
        })

        for entry in entries {
            switch entry {
            case let .header(title): submenu.addItem(header(title))
            case let .row(label, value, tint): submenu.addItem(row(label, value, tint: tint))
            }
        }
        item.submenu = submenu
        return item
    }

    /// Sol tarafta etiket, sağ tarafta değer olan tıklanamaz bir satır.
    private func row(_ label: String, _ value: String, tint: NSColor = .labelColor) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let text = NSMutableAttributedString(
            string: label,
            attributes: [.font: Self.labelFont]
        )
        text.append(NSAttributedString(
            string: "\t" + value,
            attributes: [
                .font: Self.valueFont,
                .foregroundColor: tint,
            ]
        ))
        let tab = NSTextTab(textAlignment: .right, location: valueColumn, options: [:])
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [tab]
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        item.attributedTitle = text
        item.isEnabled = false
        return item
    }

    private func subtitle(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(
            string: "    " + text,
            attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        item.isEnabled = false
        return item
    }

    // MARK: - Eylemler

    @objc private func setInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        interval = seconds
    }

    @objc private func toggleField(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let field = BarField(rawValue: raw) else { return }
        var fields = barFields
        if fields.contains(field) {
            // Menü çubuğu tamamen boş kalmasın.
            guard fields.count > 1 else { return }
            fields.remove(field)
        } else {
            fields.insert(field)
        }
        barFields = fields
    }

    @objc private func toggleGlow() {
        glowEnabled.toggle()
    }

    @objc private func previewGlow(_ sender: NSMenuItem) {
        guard let color = sender.representedObject as? NSColor else { return }
        preview(color)
    }

    @objc private func toggleGlowSmart() {
        glowSmart.toggle()
    }

    @objc private func setFanMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = FanMode(rawValue: raw) else { return }
        fanMode = mode
    }

    @objc private func setFanRule(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let rule = FanRule(rawValue: raw) else { return }
        // Kural kapatılırken kademeyi elle seçilene geri bırak.
        if rule == .off { ruleStep = .auto }
        fanRule = rule
    }

    @objc private func installHelper() {
        runPrivileged(script: "install-helper.sh",
                      prompt: "FullMod fan kontrolü yardımcısını kuracak")
    }

    @objc private func uninstallHelper() {
        fanMode = .auto
        runPrivileged(script: "uninstall-helper.sh",
                      prompt: "FullMod fan kontrolü yardımcısını kaldıracak")
    }

    @objc private func showAbout() {
        About.show()
    }

    @objc private func toggleLoginItem() {
        LoginItem.setEnabled(!LoginItem.isEnabled)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        rebuildMenu()
    }
}

private extension FanReading {
    var minMaxText: String? {
        guard let min = minRPM, let max = maxRPM else { return nil }
        var text = "aralık \(Int(min))–\(Int(max)) rpm"
        if let target = targetRPM, abs(target - rpm) > 50 {
            text += " · hedef \(Int(target))"
        }
        return text
    }
}
