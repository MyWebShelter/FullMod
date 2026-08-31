import SwiftUI
import Charts

// MARK: - 4. Temizlik

struct CleanupView: View {
    @ObservedObject var cleaner: Cleaner
    @State private var showConfirm = false
    @State private var busy = false
    @State private var showBrowsers = false
    @State private var showLeftovers = false

    var selectedSize: UInt64 { cleaner.entries.filter(\.selected).map(\.size).reduce(0, +) }
    private func entries(_ group: String) -> [Cleaner.Entry] { cleaner.entries.filter { $0.group == group } }
    private func size(_ group: String) -> UInt64 { entries(group).map(\.size).reduce(0, +) }
    private func allSelected(_ group: String) -> Bool { let e = entries(group); return !e.isEmpty && e.allSatisfy(\.selected) }
    private func select(_ group: String, _ on: Bool) { for i in cleaner.entries.indices where cleaner.entries[i].group == group { cleaner.entries[i].selected = on } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Temizlik").font(.largeTitle.bold())
                Spacer()
                if cleaner.isMeasuring { ProgressView().controlSize(.small); Text("Ölçülüyor…").foregroundStyle(.secondary) }
                Button("Yeniden ölç") { cleaner.measure() }
            }
            List {
                // 1. Önemsiz dosyalar: tek kalem
                groupRow(title: "Önemsiz dosyalar", group: "junk",
                         detail: "Uygulama önbellekleri, tarayıcı önbellekleri, günlükler, çökme raporları, 1 günden eski geçici dosyalar. Silinmesi güvenlidir; uygulamalar gerekirse yeniden oluşturur.",
                         icon: "sparkles")
                // 2. Çöp
                groupRow(title: "Çöp Kutusu", group: "trash", detail: "Finder ile boşaltılır.", icon: "trash")
                // 3. Kalıntılar
                let leftovers = entries("leftover")
                if !leftovers.isEmpty {
                    groupRow(title: "Silinmiş uygulama kalıntıları (\(leftovers.count))", group: "leftover",
                             detail: "Kurulu olmayan uygulamalardan kalan ayar ve önbellek klasörleri.", icon: "shippingbox")
                    DisclosureGroup(isExpanded: $showLeftovers) {
                        ForEach($cleaner.entries) { $entry in
                            if entry.group == "leftover" {
                                HStack {
                                    Toggle(isOn: $entry.selected) { EmptyView() }.toggleStyle(.checkbox)
                                    VStack(alignment: .leading) {
                                        Text(entry.title.replacingOccurrences(of: "Kalıntı: ", with: "")).font(.callout)
                                        Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(entry.size.readableBytes).monospacedDigit().font(.callout)
                                }
                            }
                        }
                    } label: {
                        Text("Hangileri").padding(.leading, 6)
                    }
                    .font(.callout)
                }
                // 4. Tarayıcı verileri: katlanır, uyarılı
                if !entries("browser").isEmpty {
                    DisclosureGroup(isExpanded: $showBrowsers) {
                        ForEach($cleaner.entries) { $entry in
                            if entry.group == "browser" {
                                HStack(alignment: .top) {
                                    Toggle(isOn: $entry.selected) { EmptyView() }.toggleStyle(.checkbox)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(entry.title)
                                            if entry.needsFullDisk { Text("Tam Disk Erişimi").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Color.orange.opacity(0.2))) }
                                        }
                                        Text(entry.detail).font(.caption).foregroundStyle(.secondary)
                                        if let w = entry.warning {
                                            Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.orange)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    if entry.safariMenu { Button("Safari'de sil…") { cleaner.clearSafariHistoryViaMenu() }.controlSize(.small) }
                                    Spacer()
                                    Text(entry.size.readableBytes).monospacedDigit().frame(width: 90, alignment: .trailing)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "globe").foregroundStyle(.secondary).frame(width: 22).padding(.leading, 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tarayıcı geçmişi ve çerezleri").font(.headline)
                                Text("Bunlar önemsiz değil: çerezleri silmek seni sitelerden çıkarır. Aç ve tek tek seç.").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(size("browser").readableBytes).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Text("Seçili: \(selectedSize.readableBytes)").foregroundStyle(.secondary)
                Spacer()
                Button("Temizle") { showConfirm = true }.disabled(busy || !cleaner.entries.contains(where: \.selected)).keyboardShortcut(.defaultAction)
            }
            if !cleaner.log.isEmpty {
                ScrollView { Text(cleaner.log.suffix(12).joined(separator: "\n")).font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 90)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
        }
        .padding(24)
        .onAppear { if cleaner.entries.isEmpty { cleaner.measure() } }
        .confirmationDialog("Seçili kalemler silinsin mi?", isPresented: $showConfirm, titleVisibility: .visible) {
            Button("Temizle", role: .destructive) { busy = true; cleaner.clean { busy = false } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            let warnings = Set(cleaner.entries.filter(\.selected).compactMap(\.warning)).sorted().joined(separator: "\n\n")
            Text("\(selectedSize.readableBytes) serbest kalacak. Açık tarayıcılar kapatılır." + (warnings.isEmpty ? "" : "\n\n" + warnings))
        }
    }

    private func groupRow(title: String, group: String, detail: String, icon: String) -> some View {
        HStack(alignment: .top) {
            Toggle(isOn: Binding(get: { allSelected(group) }, set: { select(group, $0) })) { EmptyView() }.toggleStyle(.checkbox)
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(size(group).readableBytes).monospacedDigit().frame(width: 90, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}
