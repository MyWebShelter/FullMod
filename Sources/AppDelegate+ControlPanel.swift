import AppKit

extension AppDelegate {
    // MARK: - Kontrol Paneli

    var theme: String {
        get { defaults.string(forKey: "theme") ?? "system" }
        set { defaults.set(newValue, forKey: "theme"); applyTheme() }
    }

    func applyTheme() {
        switch theme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    @objc func openControlPanel() {
        fullModLog("Kontrol Paneli istendi")
        controlPanel.show()
        publishAll()
    }

    /// Bölüm değişince ya da pencere açılınca her şey bir kez yayınlanır.
    func publishAll() {
        let m = metrics
        m.cpu = cpu; m.memory = memory; m.gpu = gpu; m.disk = disk; m.diskActivity = diskActivity
        m.network = network; m.battery = battery; m.fps = fps; m.snapshot = snapshot
        m.histories = history.mapValues(\.values)
        processes = ProcessReader.shared.read(top: 150); lastProcessRead = Date()
        m.processes = processes
        publishMetrics()
    }

    func publishMetrics() {
        let m = metrics
        // Her yayın SwiftUI'ı yeniden çizdirir; yalnız görünen bölümün verisi güncellenir.
        switch m.visibleSection {
        case .overview, .fan:
            m.cpu = cpu; m.memory = memory; m.gpu = gpu; m.disk = disk; m.diskActivity = diskActivity
            m.network = network; m.battery = battery; m.fps = fps; m.snapshot = snapshot
            m.histories = history.mapValues(\.values)
        case .memory:
            m.memory = memory
            m.processes = processes
        default:
            break
        }
        m.interval = interval; m.fanMode = fanMode; m.fanRule = fanRule; m.ruleStep = ruleStep
        m.helperInstalled = FanControl.isHelperInstalled
        m.enabledModules = enabledModules; m.colorful = colorful
        m.glowEnabled = glowEnabled; m.glowSmart = glowSmart
        m.reverseScroll = mouse.reverseScroll; m.closeQuits = mouse.closeQuits
        m.loginEnabled = LoginItem.isEnabled; m.theme = theme
        m.accessibilityTrusted = MouseTweaks.isTrusted
    }

    func wireActions() {
        metrics.actions = Metrics.Actions(
            toggleModule: { [weak self] module in
                guard let self else { return }
                var set = self.enabledModules
                if set.contains(module) { if set.count > 1 { set.remove(module) } } else { set.insert(module) }
                self.enabledModules = set
                self.publishMetrics()
            },
            setInterval: { [weak self] in self?.interval = $0; self?.publishMetrics() },
            setFanMode: { [weak self] in self?.fanMode = $0; self?.publishMetrics() },
            setFanRule: { [weak self] rule in
                if rule == .off { self?.ruleStep = .auto }
                self?.fanRule = rule; self?.publishMetrics()
            },
            setColorful: { [weak self] in self?.colorful = $0; self?.publishMetrics() },
            setGlow: { [weak self] in self?.glowEnabled = $0; self?.publishMetrics() },
            setGlowSmart: { [weak self] in self?.glowSmart = $0; self?.publishMetrics() },
            setReverseScroll: { [weak self] in self?.mouse.reverseScroll = $0; self?.publishMetrics() },
            setCloseQuits: { [weak self] in self?.mouse.closeQuits = $0; self?.publishMetrics() },
            setLogin: { [weak self] in LoginItem.setEnabled($0); self?.publishMetrics() },
            setTheme: { [weak self] in self?.theme = $0; self?.publishMetrics() },
            installHelper: { [weak self] in self?.installHelper() },
            uninstallHelper: { [weak self] in self?.uninstallHelper() },
            askAccessibility: { MouseTweaks.askPermission() },
            sectionChanged: { [weak self] in self?.publishAll() }
        )
    }


    func summaryRows() -> [(String, String, NSColor)] {
        var summary: [(String, String, NSColor)] = []
        if let t = snapshot.chip { summary.append(("Çip", String(format: "%.1f °C", t), color(for: t))) }
        if let fan = snapshot.fans.first {
            summary.append(("Fan", fan.rpm < 1 ? "kapalı" : "\(Int(fan.rpm.rounded())) rpm", color(forFanLoad: fan.load)))
        }
        if let cpu { summary.append(("CPU", percent(cpu.busy), .labelColor)) }
        if let memory {
            summary.append(("Bellek", "\(memory.used.readableBytes) / \(memory.total.readableBytes)", color(for: memory.pressure)))
        }
        if let gpu { summary.append(("GPU", percent(gpu.device), .labelColor)) }
        if let disk { summary.append(("Disk", "\(disk.used.readableBytes) / \(disk.total.readableBytes)", .labelColor)) }
        if let network {
            summary.append(("Ağ", "↓\(network.download.compactSpeed)  ↑\(network.upload.compactSpeed)", .labelColor))
        }
        if let battery {
            var detail = "%\(battery.percent)"
            if battery.isCharging { detail += " şarjda" } else if battery.isPlugged { detail += " fişte" }
            summary.append(("Şarj", detail, color(for: battery)))
        }
        if let watts = snapshot.systemPowerWatts { summary.append(("Güç", String(format: "%.1f W", watts), .labelColor)) }
        return summary
    }

    func updateSummaryRows() {
        let rows = summaryRows()
        for (index, entry) in summaryItems.enumerated() where index < rows.count {
            let (label, value, tint) = rows[index]
            guard label == entry.label else { continue }
            entry.item.attributedTitle = rowTitle(label, value, tint: tint)
        }
    }

    func record(_ key: String, _ value: Double?) {
        guard let value else { return }
        history[key, default: History()].push(value)
    }

    func recordHistory() {
        record("cpu", cpu?.busy)
        record("memory", memory?.ratio)
        record("gpu", gpu?.device)
        record("disk.read", diskActivity?.read)
        record("disk.write", diskActivity?.write)
        record("net.down", network?.download)
        record("net.up", network?.upload)
        record("temperature", snapshot.headline)
        record("fan", snapshot.fans.first?.rpm)
        record("battery", battery.map { Double($0.percent) })
        record("fps", fps)
    }

    func series(_ key: String, ceiling: Double) -> [Double] {
        history[key]?.normalized(by: ceiling) ?? []
    }

    /// Hız grafiklerinde tavan geçmişteki tepe değere göre; en az 100 KB/s ki
    /// sessiz ağda gürültü grafiği doldurmasın.
    func speedCeiling(_ keys: String...) -> Double {
        max(102_400, keys.map { history[$0]?.peak ?? 0 }.max() ?? 0)
    }
}
