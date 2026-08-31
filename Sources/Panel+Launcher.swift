import SwiftUI
import Charts

// MARK: - Başlatıcı

struct LauncherView: View {
    @ObservedObject var launcher: Launcher
    @State private var selected: UUID?
    @State private var draft = LaunchItem(name: "", directory: "~", command: "")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Başlatıcı").font(.largeTitle.bold())
            Text("Tek tıkla Terminal'i açar, klasöre girer ve komutu çalıştırır. Örnek: klasör ~/Projeler/site, komut npm run dev. Uzak sunucu için komut olarak ssh satırı yazabilirsin.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    List(selection: $selected) {
                        if launcher.items.isEmpty {
                            Text("Henüz kısayol yok. Sağdaki formdan ekle.").foregroundStyle(.secondary)
                        }
                        ForEach(launcher.items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.headline)
                                    Text("\(item.directory)  \(item.command.isEmpty ? "" : "→ " + item.command)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    launcher.run(item)
                                } label: { Label("Çalıştır", systemImage: "play.fill") }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                                Button {
                                    launcher.items.removeAll { $0.id == item.id }
                                    if selected == item.id { selected = nil }
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.bordered).controlSize(.small).help("Kısayolu sil")
                            }
                            .padding(.vertical, 4)
                            .tag(item.id)
                            .contextMenu {
                                Button("Çalıştır") { launcher.run(item) }
                                Button("Düzenle") { selected = item.id }
                                Divider()
                                Button("Sil", role: .destructive) { launcher.items.removeAll { $0.id == item.id }; if selected == item.id { selected = nil } }
                            }
                        }
                        .onMove { launcher.items.move(fromOffsets: $0, toOffset: $1) }
                    }
                    HStack {
                        Text("Satırdaki çöp kutusu ya da sağ tık ile silinir; sürükleyerek sıralanır.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if let m = launcher.lastMessage { Text(m).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Card(title: selected == nil ? "Yeni kısayol" : "Düzenle") {
                    let binding = Binding<LaunchItem>(
                        get: { selected.flatMap { id in launcher.items.first { $0.id == id } } ?? draft },
                        set: { value in
                            if let i = launcher.items.firstIndex(where: { $0.id == value.id }) { launcher.items[i] = value } else { draft = value }
                        })
                    TextField("Ad", text: binding.name, prompt: Text("Projem"))
                    HStack {
                        TextField("Klasör", text: binding.directory, prompt: Text("~/Projeler"))
                        Button("Seç…") {
                            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url { binding.wrappedValue.directory = (url.path as NSString).abbreviatingWithTildeInPath }
                        }
                    }
                    TextField("Komut (boşsa sadece Terminal açılır)", text: binding.command, prompt: Text("npm run dev"))
                    Picker("Uygulama", selection: binding.terminal) { Text("Terminal").tag("Terminal"); Text("iTerm").tag("iTerm") }
                        .pickerStyle(.segmented)
                    HStack {
                        if selected == nil {
                            Button("Ekle") {
                                guard !draft.name.isEmpty else { return }
                                launcher.items.append(draft)
                                draft = LaunchItem(name: "", directory: "~", command: "")
                            }
                            .keyboardShortcut(.defaultAction).disabled(draft.name.isEmpty)
                        } else {
                            Button("Yeni kısayol") { selected = nil }
                            Button("Çalıştır") { if let it = launcher.items.first(where: { $0.id == selected }) { launcher.run(it) } }
                        }
                    }
                    Text("Terminal'de ilk çalıştırmada macOS 'FullMod, Terminal'i denetlemek istiyor' diye sorar; izin ver.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 360)
            }
        }
        .padding(24)
    }
}
