import SwiftUI
import Charts

// MARK: - 2. Bellek

struct MemoryView: View {
    @ObservedObject var metrics: Metrics
    @State private var message: String?
    @State private var confirmKill: ProcessSample?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Bellek").font(.largeTitle.bold())
                Spacer()
                Button {
                    purge()
                } label: { Label("Önbelleği boşalt", systemImage: "arrow.clockwise.circle") }
                .help("Dosya önbelleğini boşaltır (macOS 'purge'). Yönetici şifresi ister; macOS belleği zaten kendisi yönetir, bu yalnız 'boş' rakamını büyütür.")
            }
            if let m = metrics.memory {
                Card(title: "Kullanım", value: "\(m.used.readableBytes) / \(m.total.readableBytes)") {
                    GeometryReader { geo in
                        HStack(spacing: 1) {
                            segment(m.app, m.total, .accentColor, geo.size.width)
                            segment(m.wired, m.total, .orange, geo.size.width)
                            segment(m.compressed, m.total, .purple, geo.size.width)
                            segment(m.cached, m.total, .gray.opacity(0.5), geo.size.width)
                            Spacer(minLength: 0)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .frame(height: 14)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                    HStack(spacing: 18) {
                        legend("Uygulama", m.app, .accentColor); legend("Sabit", m.wired, .orange)
                        legend("Sıkıştırılmış", m.compressed, .purple); legend("Önbellek", m.cached, .gray)
                        Spacer()
                        Text("Basınç: \(m.pressure.title)").foregroundStyle(m.pressure == .normal ? Color.secondary : Color.orange)
                    }
                    .font(.callout)
                }
            }
            Text("En çok bellek kullanan uygulamalar").font(.headline)
            Text("Yalnız senin açtığın uygulamalar listelenir; sistem süreçleri gösterilmez ve kapatılamaz.").font(.caption).foregroundStyle(.secondary)
            Table(userApps) {
                TableColumn("Uygulama") { p in
                    HStack { if let i = p.icon { Image(nsImage: i).resizable().frame(width: 18, height: 18) }; Text(p.name) }
                }
                TableColumn("PID") { p in Text("\(p.pid)").monospacedDigit() }.width(70)
                TableColumn("Bellek") { p in Text(p.memory.readableBytes).monospacedDigit() }.width(100)
                TableColumn("CPU") { p in Text(String(format: "%%%.1f", p.cpu)).monospacedDigit() }.width(70)
                TableColumn("") { p in
                    Button("Kapat") { confirmKill = p }.buttonStyle(.bordered).controlSize(.small)
                }.width(80)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(24)
        .alert(item: $confirmKill) { p in
            Alert(title: Text("\(p.name) kapatılsın mı?"),
                  message: Text("Kaydedilmemiş veri kaybolabilir. Uygulamaysa önce nazikçe kapatılır."),
                  primaryButton: .destructive(Text("Kapat")) { kill(p) },
                  secondaryButton: .cancel(Text("Vazgeç")))
        }
    }

    /// Dock'ta ya da menü çubuğunda yaşayan, Apple'a ait olmayan uygulamalar.
    private var userApps: [ProcessSample] {
        metrics.processes.filter { p in
            guard let app = NSRunningApplication(processIdentifier: p.pid), app.activationPolicy != .prohibited else { return false }
            if let id = app.bundleIdentifier, id.hasPrefix("com.apple.") { return app.activationPolicy == .regular && id != "com.apple.finder" }
            return true
        }
        .sorted { $0.memory > $1.memory }
    }

    private func segment(_ part: UInt64, _ total: UInt64, _ color: Color, _ width: CGFloat) -> some View {
        Rectangle().fill(color).frame(width: max(0, width * CGFloat(Double(part) / Double(max(total, 1)))))
    }
    private func legend(_ name: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 8, height: 8); Text("\(name) \(bytes.readableBytes)") }
    }

    private func kill(_ p: ProcessSample) {
        if let app = NSRunningApplication(processIdentifier: p.pid) {
            message = app.terminate() ? "\(p.name) kapatılıyor" : "\(p.name) kapatılamadı"
        } else {
            message = Darwin.kill(p.pid, SIGTERM) == 0 ? "\(p.name) sonlandırıldı" : "\(p.name) sonlandırılamadı (sistem süreci, izin yok)"
        }
    }

    private func purge() {
        let source = "do shell script \"/usr/sbin/purge\" with administrator privileges with prompt \"FullMod bellek önbelleğini boşaltacak\""
        DispatchQueue.global().async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            DispatchQueue.main.async { message = error == nil ? "Önbellek boşaltıldı" : "Vazgeçildi ya da başarısız" }
        }
    }
}
