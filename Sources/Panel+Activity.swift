import SwiftUI
import Charts

// MARK: - Etkinlik kaydı

struct ActivityView: View {
    @ObservedObject var recorder: ActivityRecorder
    @ObservedObject var vt = VirusTotal.shared
    @State private var days = 1
    @State private var confirmDelete = false
    @State private var showKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Etkinlik Kaydı").font(.largeTitle.bold())
                Spacer()
                Picker("", selection: $days) { Text("Bugün").tag(1); Text("7 gün").tag(7); Text("30 gün").tag(30) }
                    .pickerStyle(.segmented).frame(width: 240)
                Button("Yenile") { recorder.load(days: days) }
            }
            HStack(spacing: 8) {
                Text("Kayıt seviyesi:").foregroundStyle(.secondary)
                Picker("", selection: $recorder.level) { ForEach(RecordLevel.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 220)
                Text(recorder.level.detail).font(.caption).foregroundStyle(.secondary)
            }
            Text("Her şey bu Mac'te kalır (~/Library/Application Support/FullMod/kayit), 30 günden eskisi kendiliğinden silinir. İşaretleme kural tabanlıdır: sürekli yüksek CPU, aşırı bellek, imzasız ya da alışılmadık yerden (İndirilenler, geçici klasörler, gizli klasörler) çalışan programlar.")
                .font(.caption).foregroundStyle(.secondary)
            Card(title: "VirusTotal", value: vt.pending > 0 ? "\(vt.pending) sorgu bekliyor" : "") {
                HStack {
                    if showKey { TextField("API anahtarı", text: $vt.apiKey).textFieldStyle(.roundedBorder) }
                    else { SecureField("API anahtarı", text: $vt.apiKey).textFieldStyle(.roundedBorder) }
                    Button(showKey ? "Gizle" : "Göster") { showKey.toggle() }
                    Button("Anahtar al") { NSWorkspace.shared.open(URL(string: "https://www.virustotal.com/gui/my-apikey")!) }
                }
                Toggle("Açılan uygulamaları otomatik sorgula (Apple imzalılar hariç)", isOn: $vt.autoScan).disabled(!vt.isConfigured)
                HStack {
                    Button("Uygulama seç ve sorgula…") {
                        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowedContentTypes = []
                        panel.directoryURL = URL(fileURLWithPath: "/Applications")
                        if panel.runModal() == .OK, let url = panel.url { vt.scan(path: url.path, force: true) }
                    }.disabled(!vt.isConfigured)
                    if let st = vt.status { Text(st).font(.caption).foregroundStyle(.secondary) }
                }
                Text("Yalnız dosyanın SHA-256 özeti gönderilir, dosya yüklenmez. Ücretsiz anahtar dakikada 4 sorgu; sonuçlar 7 gün önbellekte. Anahtar girilmeden FullMod hiçbir ağ isteği atmaz.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if recorder.isLoading { HStack { ProgressView().controlSize(.small); Text("Okunuyor…") } }
            let flagged = recorder.usages.filter(\.isFlagged)
            if !flagged.isEmpty {
                Card(title: "İşaretlenenler", value: "\(flagged.count)") {
                    ForEach(flagged) { u in
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(u.displayName).fontWeight(.semibold)
                            Text(u.flags.joined(separator: " · ")).foregroundStyle(.orange)
                            Spacer()
                            Text(u.shortPath).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text(u.signing.rawValue).font(.caption).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
            }
            Text("Uygulama kullanımı").font(.headline)
            Table(recorder.usages) {
                TableColumn("Uygulama") { u in
                    HStack(spacing: 6) {
                        if u.isFlagged { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        Text(u.displayName)
                    }
                    .help(u.path)
                }
                TableColumn("Yol") { u in Text(u.shortPath).foregroundStyle(.secondary).lineLimit(1).help(u.path) }
                TableColumn("CPU süresi") { u in Text(Self.duration(u.cpuSeconds)).monospacedDigit() }.width(90)
                TableColumn("Ort. CPU") { u in Text(String(format: "%%%.1f", u.avgCPU)).monospacedDigit() }.width(80)
                TableColumn("Tepe CPU") { u in Text(String(format: "%%%.0f", u.cpuMax)).monospacedDigit() }.width(80)
                TableColumn("Tepe bellek") { u in Text(u.memMax.readableBytes).monospacedDigit() }.width(100)
                TableColumn("İmza") { u in Text(u.signing.rawValue).foregroundStyle(u.signing == .none ? Color.orange : Color.secondary) }.width(150)
                TableColumn("VirusTotal") { u in
                    if let r = vt.result(for: u.path) {
                        Text(r.summary).foregroundStyle(r.isBad ? Color.red : Color.green)
                    } else if vt.isConfigured, u.signing != .apple, u.signing != .system {
                        Button("Sorgula") { vt.scan(path: u.path) }.controlSize(.mini)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }.width(170)
                TableColumn("Örnek") { u in Text("\(u.samples)").monospacedDigit().foregroundStyle(.secondary) }.width(60)
            }
            Text("Açılış ve kapanışlar").font(.headline)
            Table(recorder.events) {
                TableColumn("Zaman") { e in Text(Self.time.string(from: e.time)).monospacedDigit() }.width(110)
                TableColumn("Olay") { e in Text(e.kind == "launch" ? "açıldı" : "kapandı").foregroundStyle(e.kind == "launch" ? Color.green : Color.secondary) }.width(70)
                TableColumn("Uygulama") { e in
                    HStack(spacing: 6) {
                        if e.suspicious { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        Text(e.name)
                    }
                }
                TableColumn("Yol") { e in Text((e.path as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1) }
                TableColumn("İmza") { e in Text(e.signing.rawValue).foregroundStyle(e.signing == .none ? Color.orange : Color.secondary) }.width(150)
            }
            .frame(height: 200)
            HStack {
                Text("Kayıt boyutu: \(recorder.logSize.readableBytes)").foregroundStyle(.secondary)
                Button("Klasörü aç") { NSWorkspace.shared.open(recorder.directory) }
                Spacer()
                Button("Kayıtları sil") { confirmDelete = true }.tint(.red)
            }
        }
        .padding(24)
        .onAppear { recorder.load(days: days) }
        .onChange(of: days) { d in recorder.load(days: d) }
        .confirmationDialog("Tüm etkinlik kayıtları silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Sil", role: .destructive) { recorder.deleteAll() }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"; f.locale = Locale(identifier: "tr_TR"); return f }()
    static func duration(_ seconds: Double) -> String {
        if seconds >= 3600 { return String(format: "%.1f sa", seconds / 3600) }
        if seconds >= 60 { return String(format: "%.0f dk", seconds / 60) }
        return String(format: "%.0f sn", seconds)
    }
}
