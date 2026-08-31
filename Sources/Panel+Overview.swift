import SwiftUI
import Charts

// MARK: - 1. Genel bakış

struct OverviewView: View {
    @ObservedObject var metrics: Metrics
    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Genel Bakış").font(.largeTitle.bold())
                LazyVGrid(columns: columns, spacing: 14) {
                    Card(title: "CPU", value: metrics.cpu.map { $0.busy.percentText } ?? "—") {
                        HistoryChart(series: [("CPU", metrics.series("cpu"), .accentColor)])
                        if let cpu = metrics.cpu {
                            HStack { StatRow(label: "Kullanıcı", value: cpu.user.percentText); StatRow(label: "Sistem", value: cpu.system.percentText) }
                            StatRow(label: "Yük ortalaması", value: cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: "  "))
                        }
                    }
                    Card(title: "Bellek", value: metrics.memory.map { "\($0.used.readableBytes) / \($0.total.readableBytes)" } ?? "—") {
                        HistoryChart(series: [("Bellek", metrics.series("memory"), .purple)])
                        if let m = metrics.memory {
                            HStack { StatRow(label: "Uygulama", value: m.app.readableBytes); StatRow(label: "Sıkıştırılmış", value: m.compressed.readableBytes) }
                            StatRow(label: "Basınç", value: m.pressure.title, color: m.pressure == .normal ? .primary : .orange)
                        }
                    }
                    Card(title: "Disk", value: metrics.disk.map { "\($0.used.readableBytes) / \($0.total.readableBytes)" } ?? "—") {
                        let c = speedCeiling([metrics.series("disk.read"), metrics.series("disk.write")])
                        HistoryChart(series: [("Okuma", metrics.series("disk.read").map { $0 / c }, .blue),
                                              ("Yazma", metrics.series("disk.write").map { $0 / c }, .red)])
                        if let a = metrics.diskActivity {
                            HStack { StatRow(label: "Okuma", value: a.read.readableSpeed, color: .blue); StatRow(label: "Yazma", value: a.write.readableSpeed, color: .red) }
                        }
                        if let d = metrics.disk { StatRow(label: "Boş", value: d.free.readableBytes) }
                    }
                    Card(title: "Ağ", value: metrics.network.map { "↓\($0.download.compactSpeed) ↑\($0.upload.compactSpeed)" } ?? "—") {
                        let c = speedCeiling([metrics.series("net.down"), metrics.series("net.up")])
                        HistoryChart(series: [("İndirme", metrics.series("net.down").map { $0 / c }, .blue),
                                              ("Yükleme", metrics.series("net.up").map { $0 / c }, .red)])
                        if let n = metrics.network {
                            HStack { StatRow(label: "İndirme", value: n.download.readableSpeed, color: .blue); StatRow(label: "Yükleme", value: n.upload.readableSpeed, color: .red) }
                            StatRow(label: "Arayüz", value: [n.interfaceName, n.interface, n.localIP].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                    Card(title: "Sıcaklık", value: metrics.snapshot.headline.map { String(format: "%.0f °C", $0) } ?? "—") {
                        HistoryChart(series: [("Çip", metrics.series("temperature").map { $0 / 110 }, .orange)])
                        HStack {
                            if let t = metrics.snapshot.chip { StatRow(label: "Çip", value: String(format: "%.1f °C", t), color: tempColor(t)) }
                            if let t = metrics.snapshot.ssd { StatRow(label: "SSD", value: String(format: "%.1f °C", t), color: tempColor(t)) }
                        }
                        if let fan = metrics.snapshot.fans.first { StatRow(label: "Fan", value: fan.rpm < 1 ? "kapalı" : "\(Int(fan.rpm)) rpm") }
                    }
                    Card(title: "GPU", value: metrics.gpu.map { $0.device.percentText } ?? "—") {
                        HistoryChart(series: [("GPU", metrics.series("gpu"), .teal)])
                        if let g = metrics.gpu {
                            HStack { StatRow(label: "Çizim", value: g.renderer.percentText); StatRow(label: "Bellek", value: g.memoryInUse.readableBytes) }
                        }
                    }
                    if let b = metrics.battery {
                        Card(title: "Pil", value: "%\(b.percent)") {
                            HistoryChart(series: [("Pil", metrics.series("battery").map { $0 / 100 }, .green)])
                            HStack {
                                StatRow(label: "Durum", value: b.isCharging ? "şarj oluyor" : b.isPlugged ? "fişte" : "pilde")
                                if let h = b.health { StatRow(label: "Sağlık", value: h.percentText) }
                            }
                            if let w = b.powerWatts { StatRow(label: w < 0 ? "Çekilen güç" : "Alınan güç", value: String(format: "%.1f W", abs(w))) }
                        }
                    }
                    if let fps = metrics.fps {
                        Card(title: "FPS", value: "\(Int(fps.rounded()))") {
                            HistoryChart(series: [("FPS", metrics.series("fps").map { $0 / max(1, FPSMeter.shared.nominal) }, .green)])
                            StatRow(label: "Ekran", value: FPSMeter.shared.displayName)
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}
