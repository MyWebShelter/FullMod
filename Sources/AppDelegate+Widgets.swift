import AppKit

extension AppDelegate {
    // MARK: - Widget'lar

    func updateWidgets() {
        for (module, item) in items {
            item.setStyle(widgetStyle(for: module))
        }
    }

    func widgetStyle(for module: Module) -> WidgetStyle {
        switch module {
        case .temperature:
            guard let temp = snapshot.headline else { return .mini(label: "Çip", value: "—", color: .labelColor) }
            return .mini(label: snapshot.chip != nil ? "Çip" : "Sıcaklık",
                         value: "\(Int(temp.rounded()))°", color: color(for: temp))
        case .fan:
            guard let fan = snapshot.fans.first else { return .mini(label: "Fan", value: "—", color: .labelColor) }
            return .mini(label: "Fan", value: fan.rpm < 1 ? "0" : "\(Int(fan.rpm.rounded()))",
                         color: color(forFanLoad: fan.load))
        case .cpu:
            guard let cpu else { return .mini(label: "CPU", value: "—", color: .labelColor) }
            return .mini(label: "CPU", value: percent(cpu.busy), color: utilizationColor(cpu.busy))
        case .gpu:
            guard let gpu else { return .mini(label: "GPU", value: "—", color: .labelColor) }
            return .mini(label: "GPU", value: percent(gpu.device), color: utilizationColor(gpu.device))
        case .memory:
            guard let memory else { return .mini(label: "RAM", value: "—", color: .labelColor) }
            let tint = memory.pressure == .normal ? utilizationColor(memory.ratio) : color(for: memory.pressure)
            return .mini(label: "RAM", value: percent(memory.ratio), color: tint)
        case .disk:
            guard let disk else { return .mini(label: "SSD", value: "—", color: .labelColor) }
            return .mini(label: "SSD", value: percent(disk.ratio), color: utilizationColor(disk.ratio, steps: (0.7, 0.85, 0.95)))
        case .network:
            return .speed(download: network?.download ?? 0, upload: network?.upload ?? 0)
        case .clipboard:
            return .icon(symbol: "doc.on.clipboard")
        case .fps:
            guard let fps else { return .mini(label: "FPS", value: "—", color: .labelColor) }
            return .mini(label: "FPS", value: "\(Int(fps.rounded()))", color: .labelColor)
        case .battery:
            guard let battery else { return .mini(label: "Pil", value: "—", color: .labelColor) }
            return .battery(percent: battery.percent, charging: battery.isCharging,
                            plugged: battery.isPlugged, color: batteryColor(battery))
        }
    }

    func percent(_ ratio: Double) -> String {
        "%\(Int((ratio * 100).rounded()))"
    }

    /// Yük rengi, Stats'taki gibi dört kademe: yeşil → sarı → turuncu → kırmızı.
    func utilizationColor(_ value: Double, steps: (Double, Double, Double) = (0.3, 0.6, 0.8)) -> NSColor {
        guard colorful else { return .labelColor }
        if value >= steps.2 { return .systemRed }
        if value >= steps.1 { return .systemOrange }
        if value >= steps.0 { return Self.readableYellow }
        return .systemGreen
    }

    /// Açık menü çubuğunda sistem sarısı okunmuyor; açık temada koyu hardal, koyuda sistem sarısı.
    static let readableYellow = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemYellow
            : NSColor(srgbRed: 0.72, green: 0.52, blue: 0.0, alpha: 1)
    }

    /// Pil rengi: şarjda ya da yarıdan fazlaysa yeşil, %20'ye kadar turuncu, altı kırmızı.
    func batteryColor(_ battery: BatteryState) -> NSColor {
        guard colorful else {
            if battery.isCharging { return Self.highColor }
            return battery.percent <= Self.lowCharge && !battery.isPlugged ? Self.lowColor : .labelColor
        }
        if battery.isCharging || battery.percent > 50 { return .systemGreen }
        if battery.percent > Self.lowCharge { return .systemOrange }
        return .systemRed
    }

    /// Sıcaklık rengi. Apple Silicon yük altında rahatça 85 °C görür, o yüzden
    /// turuncu 75'ten, kırmızı 90'dan başlıyor ki sürekli alarm vermesin.
    func color(for temperature: Double?) -> NSColor {
        guard let temperature else { return .labelColor }
        switch temperature {
        case ..<75: return .labelColor
        case ..<90: return .systemOrange
        default: return .systemRed
        }
    }

    /// Fan rengi: eşikli değil, sürekli geçişli. Fan durduğunda metin rengi
    /// (açık temada siyah, koyuda beyaz), hızlandıkça maviye doğru süzülür.
    func color(forFanLoad load: Double?) -> NSColor {
        guard let load else { return .labelColor }
        let amount = CGFloat(Swift.min(Swift.max(load, 0), 1))
        return NSColor(name: nil) { appearance in
            var base = NSColor.black
            var tint = NSColor.systemBlue
            appearance.performAsCurrentDrawingAppearance {
                base = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
                tint = NSColor.systemBlue.usingColorSpace(.sRGB) ?? .systemBlue
            }
            func blend(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * amount }
            return NSColor(srgbRed: blend(base.redComponent, tint.redComponent),
                           green: blend(base.greenComponent, tint.greenComponent),
                           blue: blend(base.blueComponent, tint.blueComponent),
                           alpha: 1)
        }
    }

    /// Şarj rengi: çerçevenin kullandığı eşiklerin ve renklerin aynısı.
    func color(for battery: BatteryState) -> NSColor {
        if battery.percent >= Self.highCharge { return Self.highColor }
        if battery.percent <= Self.lowCharge { return Self.lowColor }
        return .labelColor
    }

    func color(for pressure: MemoryUsage.Pressure) -> NSColor {
        switch pressure {
        case .normal: return .labelColor
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }
}
