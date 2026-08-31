import AppKit

extension AppDelegate {
    // MARK: - Popover içerikleri

    func model(for module: Module) -> PanelModel {
        var m = PanelModel()
        func row(_ label: String, _ value: String, _ color: NSColor = .labelColor) {
            m.elements.append(.row(label: label, value: value, color: color))
        }
        func pct(_ v: Double) -> String { percent(v) }

        switch module {
        case .cpu:
            m.elements.append(.header(title: "CPU", value: cpu.map { pct($0.busy) } ?? "—"))
            m.elements.append(.section("Kullanım geçmişi"))
            m.elements.append(.chart(series: [series("cpu", ceiling: 1)], colors: [.controlAccentColor],
                                     capacity: History.capacity, legend: []))
            if let cpu {
                var groups: [(name: String, values: [Double])] = []
                var index = 0
                for cluster in SystemLoad.shared.clusters where index < cpu.cores.count {
                    let end = min(cpu.cores.count, index + cluster.count)
                    groups.append((cluster.name, Array(cpu.cores[index..<end])))
                    index = end
                }
                if index < cpu.cores.count { groups.append(("Çekirdekler", Array(cpu.cores[index...]))) }
                m.elements.append(.section("Çekirdekler"))
                m.elements.append(.bars(groups: groups))
                m.elements.append(.section("Ayrıntılar"))
                row("Sistem", pct(cpu.system))
                row("Kullanıcı", pct(cpu.user))
                row("Boşta", pct(cpu.idle))
                row("Yük ortalaması", cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: "  "))
            }
            if let chip = snapshot.chip { row("Sıcaklık", String(format: "%.1f °C", chip), color(for: chip)) }
            let top = processes.filter { $0.cpu > 0 }.sorted { $0.cpu > $1.cpu }.prefix(5)
            if !top.isEmpty {
                m.elements.append(.section("En çok CPU kullananlar"))
                for p in top { m.elements.append(.process(icon: p.icon, name: p.name, value: String(format: "%%%.1f", p.cpu))) }
            } else if items[.cpu]?.popover.isShown == true {
                m.elements.append(.section("En çok CPU kullananlar"))
                m.elements.append(.note("Ölçülüyor…"))
            }

        case .memory:
            m.elements.append(.header(title: "Bellek",
                                      value: memory.map { "\($0.used.readableBytes) / \($0.total.readableBytes)" } ?? "—"))
            m.elements.append(.section("Kullanım geçmişi"))
            m.elements.append(.chart(series: [series("memory", ceiling: 1)], colors: [.controlAccentColor],
                                     capacity: History.capacity, legend: []))
            if let memory {
                let free = memory.total > memory.used ? memory.total - memory.used : 0
                m.elements.append(.capacity(ratio: memory.ratio, left: "Kullanılan \(memory.used.readableBytes)",
                                            right: "Boş \(free.readableBytes)",
                                            color: memory.pressure == .normal ? .controlAccentColor : color(for: memory.pressure)))
                m.elements.append(.section("Ayrıntılar"))
                row("Uygulama belleği", memory.app.readableBytes)
                row("Sabitlenmiş", memory.wired.readableBytes)
                row("Sıkıştırılmış", memory.compressed.readableBytes)
                row("Önbellek dosyaları", memory.cached.readableBytes)
                row("Takas", memory.swapTotal > 0
                    ? "\(memory.swapUsed.readableBytes) / \(memory.swapTotal.readableBytes)" : "kullanılmıyor")
                row("Basınç", memory.pressure.title, color(for: memory.pressure))
            }
            let top = processes.sorted { $0.memory > $1.memory }.prefix(5)
            if !top.isEmpty {
                m.elements.append(.section("En çok bellek kullananlar"))
                for p in top { m.elements.append(.process(icon: p.icon, name: p.name, value: p.memory.readableBytes)) }
            }

        case .gpu:
            m.elements.append(.header(title: "GPU", value: gpu.map { pct($0.device) } ?? "—"))
            m.elements.append(.section("Kullanım geçmişi"))
            m.elements.append(.chart(series: [series("gpu", ceiling: 1)], colors: [.controlAccentColor],
                                     capacity: History.capacity, legend: []))
            if let gpu {
                m.elements.append(.section("Ayrıntılar"))
                row("Çizim", pct(gpu.renderer))
                row("Döşeme", pct(gpu.tiler))
                row("Bellek", gpu.memoryInUse.readableBytes)
            }
            if let chip = snapshot.chip { row("Çip sıcaklığı", String(format: "%.1f °C", chip), color(for: chip)) }

        case .disk:
            m.elements.append(.header(title: "Disk", value: disk.map { pct($0.ratio) } ?? "—"))
            m.elements.append(.section("Okuma / yazma"))
            let ceiling = speedCeiling("disk.read", "disk.write")
            m.elements.append(.chart(series: [series("disk.read", ceiling: ceiling), series("disk.write", ceiling: ceiling)],
                                     colors: [.systemBlue, .systemRed], capacity: History.capacity,
                                     legend: ["Okuma", "Yazma"]))
            if let disk {
                m.elements.append(.capacity(ratio: disk.ratio, left: "Kullanılan \(disk.used.readableBytes)",
                                            right: "Boş \(disk.free.readableBytes)",
                                            color: disk.ratio > 0.9 ? .systemRed : .controlAccentColor))
                m.elements.append(.section("Ayrıntılar"))
                row("Bölüm", disk.name)
                row("Toplam", disk.total.readableBytes)
            }
            if let diskActivity {
                row("Okuma", diskActivity.read.readableSpeed, .systemBlue)
                row("Yazma", diskActivity.write.readableSpeed, .systemRed)
            }
            if let ssd = snapshot.ssd { row("SSD sıcaklığı", String(format: "%.1f °C", ssd), color(for: ssd)) }

        case .network:
            m.elements.append(.header(title: "Ağ", value: network.map {
                "↓\($0.download.compactSpeed) ↑\($0.upload.compactSpeed)" } ?? "—"))
            m.elements.append(.section("Hız geçmişi"))
            let ceiling = speedCeiling("net.down", "net.up")
            m.elements.append(.chart(series: [series("net.down", ceiling: ceiling), series("net.up", ceiling: ceiling)],
                                     colors: [.systemBlue, .systemRed], capacity: History.capacity,
                                     legend: ["İndirme", "Yükleme"]))
            m.elements.append(.section("Ayrıntılar"))
            if let network {
                if let iface = network.interface {
                    row("Arayüz", network.interfaceName.map { "\($0) (\(iface))" } ?? iface)
                }
                row("Yerel IP", network.localIP ?? "bağlı değil")
                row("İndirme", network.download.readableSpeed, .systemBlue)
                row("Yükleme", network.upload.readableSpeed, .systemRed)
                row("Toplam indirme", network.totalDownload.readableBytes)
                row("Toplam yükleme", network.totalUpload.readableBytes)
                m.elements.append(.note("Toplamlar FullMod açıldığından beri sayılıyor."))
            } else {
                m.elements.append(.note("Ölçülüyor…"))
            }

        case .battery:
            m.elements.append(.header(title: "Pil", value: battery.map { "%\($0.percent)" } ?? "—"))
            m.elements.append(.section("Şarj geçmişi"))
            m.elements.append(.chart(series: [series("battery", ceiling: 100)], colors: [Self.highColor],
                                     capacity: History.capacity, legend: []))
            guard let battery else {
                m.elements.append(.note("Bu makinede pil yok."))
                break
            }
            m.elements.append(.section("Ayrıntılar"))
            let state = battery.isCharging ? "şarj oluyor" : battery.isPlugged ? "fişte, şarj bitti" : "pilde"
            row("Durum", state, color(for: battery))
            if let minutes = battery.minutesRemaining {
                let text = minutes >= 60 ? "\(minutes / 60) sa \(minutes % 60) dk" : "\(minutes) dk"
                row(battery.isCharging ? "Dolmasına" : "Bitmesine", text)
            } else if !battery.isPlugged {
                row("Kalan süre", "hesaplanıyor")
            }
            if let health = battery.health { row("Sağlık", pct(health), health < 0.8 ? .systemOrange : .labelColor) }
            if let cycles = battery.cycleCount { row("Döngü sayısı", "\(cycles)") }
            if let temperature = battery.temperature { row("Sıcaklık", String(format: "%.1f °C", temperature)) }
            if let current = battery.currentCapacity, let maximum = battery.maxCapacity {
                row("Kapasite", "\(current) / \(maximum) mAh")
            }
            if let design = battery.designCapacity { row("Tasarım kapasitesi", "\(design) mAh") }
            if let watts = battery.powerWatts {
                row(watts < 0 ? "Çekilen güç" : "Alınan güç", String(format: "%.1f W", abs(watts)))
            }
            if let voltage = battery.voltage { row("Gerilim", String(format: "%.2f V", voltage)) }
            if let amperage = battery.amperage { row("Akım", String(format: "%.2f A", amperage)) }
            if battery.isPlugged {
                var adapter = battery.adapterWatts.map { "\($0) W" } ?? "takılı"
                if let name = battery.adapterName, !name.isEmpty { adapter = "\(name), \(adapter)" }
                row("Adaptör", adapter)
            }
            if let system = snapshot.systemPowerWatts { row("Sistem gücü", String(format: "%.1f W", system)) }

        case .clipboard:
            m.elements.append(.header(title: "Pano", value: "\(clipboard.store.items.count) kayıt"))
            m.elements.append(.note("Tıklayınca ya da ⌘⌥V ile geçmiş penceresi açılır."))

        case .fps:
            let meter = FPSMeter.shared
            m.elements.append(.header(title: "FPS", value: fps.map { "\(Int($0.rounded()))" } ?? "—"))
            m.elements.append(.section("Kare hızı geçmişi"))
            m.elements.append(.chart(series: [series("fps", ceiling: meter.nominal)], colors: [.systemGreen],
                                     capacity: History.capacity, legend: []))
            m.elements.append(.section("Ayrıntılar"))
            row("Ekran", meter.displayName)
            row("Şu an", fps.map { String(format: "%.1f Hz", $0) } ?? "ölçülüyor")
            row("En yüksek", String(format: "%.0f Hz", meter.nominal))
            if let h = history["fps"], !h.values.isEmpty {
                row("Son 4 dakikada", String(format: "%.0f – %.0f Hz", h.values.min() ?? 0, h.peak))
            }
            if meter.usesScreenStream {
                m.elements.append(.note("Ekranın gerçekten güncellendiği kare sayısı: boşta 0'a iner, animasyonda 120'ye çıkar."))
            } else {
                m.elements.append(.note("Ekran Kaydı izni yok: nominal hız gösteriliyor. Gerçek kare sayısı için Sistem Ayarları →"))
                m.elements.append(.note("Gizlilik → Ekran Kaydı'nda FullMod'u aç, sonra FullMod'u yeniden başlat."))
            }

        case .temperature:
            m.elements.append(.header(title: "Sıcaklık", value: snapshot.headline.map { "\(Int($0.rounded()))°" } ?? "—"))
            m.elements.append(.section("Çip sıcaklığı geçmişi"))
            m.elements.append(.chart(series: [series("temperature", ceiling: 110)], colors: [.systemOrange],
                                     capacity: History.capacity, legend: []))
            m.elements.append(.section("Ayrıntılar"))
            func temp(_ label: String, _ value: Double?) {
                guard let value else { return }
                row(label, String(format: "%.1f °C", value), color(for: value))
            }
            temp("Çip", snapshot.chip)
            temp("Kart", snapshot.board)
            temp("SSD", snapshot.ssd)
            temp("Pil", snapshot.battery)
            appendFanControls(to: &m, module: .temperature)
            let hottest = snapshot.temperatures.sorted { $0.celsius > $1.celsius }.prefix(8)
            if !hottest.isEmpty {
                m.elements.append(.section("En sıcak sensörler (\(snapshot.temperatures.count) sensör)"))
                for reading in hottest {
                    row(reading.name, String(format: "%.1f °C", reading.celsius), color(for: reading.celsius))
                }
            }

        case .fan:
            let fan = snapshot.fans.first
            m.elements.append(.header(title: "Fan", value: fan.map { $0.rpm < 1 ? "kapalı" : "\(Int($0.rpm.rounded())) rpm" } ?? "—"))
            m.elements.append(.section("Devir geçmişi"))
            m.elements.append(.chart(series: [series("fan", ceiling: fan?.maxRPM ?? max(1, history["fan"]?.peak ?? 1))],
                                     colors: [.systemBlue], capacity: History.capacity, legend: []))
            m.elements.append(.section("Ayrıntılar"))
            if snapshot.fans.isEmpty {
                row("Fan", SensorReader.shared.detectedFanCount == 0 ? "algılanmadı" : "okunamıyor")
            }
            for fan in snapshot.fans {
                let name = snapshot.fans.count > 1 ? "Fan \(fan.index + 1)" : "Devir"
                row(name, fan.rpm < 1 ? "kapalı" : "\(Int(fan.rpm.rounded())) rpm", color(forFanLoad: fan.load))
                if let min = fan.minRPM, let max = fan.maxRPM { row("Aralık", "\(Int(min))–\(Int(max)) rpm") }
                if let target = fan.targetRPM, target > 0 { row("Hedef", "\(Int(target)) rpm") }
                if let load = fan.load { row("Yük", pct(load), color(forFanLoad: load)) }
            }
            if let chip = snapshot.chip { row("Çip sıcaklığı", String(format: "%.1f °C", chip), color(for: chip)) }
            appendFanControls(to: &m, module: .fan)
        }
        return m
    }

    /// Fan kademesi ve sıcaklık kuralı düğmeleri; Fan ve Sıcaklık panellerinde ortak.
    func appendFanControls(to m: inout PanelModel, module: Module) {
        let installed = FanControl.isHelperInstalled
        m.elements.append(.section("Fan kademesi"))
        m.elements.append(.fanControl)
        if !installed {
            m.elements.append(.note("Yardımcı gerekiyor: sağ tık → Fan kademesi → Fan kontrolünü kur…"))
        } else if fanRule != .off {
            var line = "Kural şu an \(ruleStep.title) seçti"
            if let t = snapshot.headline { line += String(format: " (%.0f °C)", t) }
            if let detail = fanRule.detail { line += " · \(detail)" }
            m.elements.append(.note(line + " · kapatmak için sağ tık → Fan kademesi"))
        } else if fanCommandFailed {
            m.elements.append(.note("Yardımcı komutu kabul etmedi."))
        } else if let fan = snapshot.fans.first, let min = fan.minRPM, let max = fan.maxRPM {
            let targets = FanMode.allCases.compactMap { mode -> String? in
                mode.targetRPM(min: min, max: max).map { "\(mode == .auto ? "Otomatik" : mode.title) \(Int($0.rounded()))" }
            }
            m.elements.append(.note("Hedefler: " + targets.joined(separator: " · ") + " rpm"))
        }
        guard let item = items[module] else { return }
        let control = item.panel.fanSegments
        if control.segmentCount != FanMode.allCases.count {
            control.segmentCount = FanMode.allCases.count
            for (index, mode) in FanMode.allCases.enumerated() {
                control.setLabel(mode == .auto ? "Otomatik" : mode.title, forSegment: index)
                control.setWidth(0, forSegment: index)
            }
        }
        let current = fanRule != .off ? ruleStep : fanMode
        control.selectedSegment = FanMode.allCases.firstIndex(of: current) ?? 0
        control.isEnabled = installed && fanRule == .off

    }
}
