import SwiftUI
import Charts

// MARK: - 6. Fan ve sıcaklık

struct FanView: View {
    @ObservedObject var metrics: Metrics

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Fan ve Sıcaklık").font(.largeTitle.bold())
                HStack(alignment: .top, spacing: 14) {
                    Card(title: "Çip sıcaklığı", value: metrics.snapshot.headline.map { String(format: "%.1f °C", $0) } ?? "—") {
                        HistoryChart(series: [("Çip", metrics.series("temperature").map { $0 / 110 }, .orange)], height: 160)
                    }
                    Card(title: "Fan devri", value: metrics.snapshot.fans.first.map { $0.rpm < 1 ? "kapalı" : "\(Int($0.rpm)) rpm" } ?? "—") {
                        let maxRPM = metrics.snapshot.fans.first?.maxRPM ?? max(1, metrics.series("fan").max() ?? 1)
                        HistoryChart(series: [("Fan", metrics.series("fan").map { $0 / maxRPM }, .blue)], ceiling: 1, height: 160)
                    }
                }
                Card(title: "Fan kademesi") {
                    if !metrics.helperInstalled {
                        Text("Kademeyi değiştirmek için root yardımcısı gerekiyor (yalnız fan hedefini yazar, geri alınabilir).").font(.callout).foregroundStyle(.secondary)
                        Button("Fan kontrolünü kur…") { metrics.actions.installHelper() }
                    } else {
                        Picker("Kademe", selection: Binding(get: { metrics.fanRule != .off ? metrics.ruleStep : metrics.fanMode },
                                                            set: { metrics.actions.setFanMode($0) })) {
                            ForEach(FanMode.allCases, id: \.self) { Text($0 == .auto ? "Otomatik (sistem)" : $0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).disabled(metrics.fanRule != .off)
                        if metrics.fanRule != .off {
                            HStack {
                                Text("Sıcaklığa göre kural açık (\(metrics.fanRule.title)); kademe kural tarafından seçiliyor.").font(.caption).foregroundStyle(.secondary)
                                Button("Kuralı kapat") { metrics.actions.setFanRule(.off) }.controlSize(.small)
                            }
                        }
                        Text("Otomatik: sistemin kendi fan yönetimi. Orta ve Tam güç sabit devir.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Card(title: "Sensörler", value: "\(metrics.snapshot.temperatures.count)") {
                    let cols = [GridItem(.adaptive(minimum: 220), spacing: 8)]
                    LazyVGrid(columns: cols, spacing: 6) {
                        ForEach(metrics.snapshot.temperatures.sorted { $0.celsius > $1.celsius }, id: \.name) { t in
                            StatRow(label: t.name, value: String(format: "%.1f °C", t.celsius), color: tempColor(t.celsius))
                        }
                    }
                    if let w = metrics.snapshot.systemPowerWatts { StatRow(label: "Sistem gücü", value: String(format: "%.1f W", w)) }
                }
            }
            .padding(24)
        }
    }
}

struct RecordLevelCard: View {
    @ObservedObject var recorder = ActivityRecorder.shared
    var body: some View {
        Card(title: "Etkinlik kaydı") {
            Picker("Seviye", selection: $recorder.level) { ForEach(RecordLevel.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
            ForEach(RecordLevel.allCases, id: \.self) { l in
                HStack(alignment: .top, spacing: 6) {
                    Text(l.title + ":").fontWeight(l == recorder.level ? .semibold : .regular).frame(width: 50, alignment: .leading)
                    Text(l.detail).foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            Text("Kayıtlar yalnız bu Mac'te tutulur; Etkinlik Kaydı bölümünden silinebilir.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 7. Ayarlar

struct SettingsView: View {
    @ObservedObject var metrics: Metrics

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Ayarlar").font(.largeTitle.bold())
                Card(title: "Menü çubuğunda gösterilenler") {
                    let cols = [GridItem(.adaptive(minimum: 160), spacing: 8)]
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 8) {
                        ForEach(Module.allCases, id: \.self) { m in
                            Toggle(m.title, isOn: Binding(get: { metrics.enabledModules.contains(m) }, set: { _ in metrics.actions.toggleModule(m) }))
                        }
                    }
                    Text("Öğeleri ⌘ basılı tutup sürükleyerek sıralayabilirsin. Çentikli ekranda yer kalmazsa en soldakiler gizlenir.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Değerleri renklendir (yeşil → sarı → turuncu → kırmızı)", isOn: Binding(get: { metrics.colorful }, set: { metrics.actions.setColorful($0) }))
                }
                Card(title: "Genel") {
                    Picker("Yenileme aralığı", selection: Binding(get: { metrics.interval }, set: { metrics.actions.setInterval($0) })) {
                        ForEach([1.0, 2.0, 5.0, 10.0], id: \.self) { Text("\(Int($0)) saniye").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Tema", selection: Binding(get: { metrics.theme }, set: { metrics.actions.setTheme($0) })) {
                        Text("Sistem").tag("system"); Text("Açık").tag("light"); Text("Koyu").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    Toggle("Girişte otomatik başlat", isOn: Binding(get: { metrics.loginEnabled }, set: { metrics.actions.setLogin($0) }))
                }
                RecordLevelCard()
                Card(title: "Şarj çerçevesi") {
                    Toggle("Açık (%80+ fişteyken yeşil, %20− pildeyken kırmızı)", isOn: Binding(get: { metrics.glowEnabled }, set: { metrics.actions.setGlow($0) }))
                    Toggle("Fişten çekince yeşil, takınca kırmızı sönsün", isOn: Binding(get: { metrics.glowSmart }, set: { metrics.actions.setGlowSmart($0) })).disabled(!metrics.glowEnabled)
                }
                Card(title: "Fare") {
                    Toggle("Fare tekerleği ters (trackpad değişmez)", isOn: Binding(get: { metrics.reverseScroll }, set: { metrics.actions.setReverseScroll($0) }))
                    Toggle("Kırmızı çarpı son pencereyse uygulamadan çıkar", isOn: Binding(get: { metrics.closeQuits }, set: { metrics.actions.setCloseQuits($0) }))
                    HStack {
                        Text(metrics.accessibilityTrusted ? "Erişilebilirlik izni var" : "Erişilebilirlik izni yok: fare düzeltmeleri ve pano yapıştırma çalışmaz")
                            .font(.callout).foregroundStyle(metrics.accessibilityTrusted ? Color.secondary : Color.orange)
                        if !metrics.accessibilityTrusted { Button("İzin ver…") { metrics.actions.askAccessibility() } }
                    }
                }
                Card(title: "Hakkında") {
                    Text("FullMod \(BuildInfo.version) · yapım \(BuildInfo.buildNumber) · \(BuildInfo.machine)").font(.callout).foregroundStyle(.secondary)
                    Text("Ağ erişimi yok, telemetri yok; her şey bu makinede kalır.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
    }
}
