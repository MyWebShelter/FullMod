import SwiftUI
import Charts

// MARK: - Pencere

/// Kontrol Paneli: menü çubuğundaki özetin ayrıntılı hâli. Açıkken uygulama Dock'ta görünür
/// (⌘Tab, ⌘W çalışsın diye), kapanınca yine sadece menü çubuğunda yaşar.
final class ControlPanel: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    let metrics: Metrics
    let clipboard: ClipboardManager
    let scanner = DiskScanner()
    let cleaner = Cleaner()
    let launcher: Launcher
    var isVisible: Bool { window?.isVisible ?? false }

    init(metrics: Metrics, clipboard: ClipboardManager, launcher: Launcher) {
        self.metrics = metrics
        self.clipboard = clipboard
        self.launcher = launcher
        super.init()
    }

    func show(section: PanelSection? = nil) {
        if window == nil {
            let root = RootView(metrics: metrics, clipboard: clipboard, scanner: scanner, cleaner: cleaner,
                                launcher: launcher, initial: section ?? .overview)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "FullMod Kontrol Paneli"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.contentViewController = NSHostingController(rootView: root)
            w.minSize = NSSize(width: 860, height: 560)
            w.isReleasedWhenClosed = false
            w.delegate = self
            // İçeriğe göre boyut: ekranı kaplamak yerine ortada makul bir pencere; kullanıcı büyütürse hatırlanır.
            // contentViewController atanınca pencere SwiftUI'ın "sığdırma" boyutuna (1×1) çekilir;
            // boyut ondan sonra verilmeli.
            w.setContentSize(NSSize(width: 1080, height: 720))
            w.setFrameAutosaveName("FullModKontrolPaneli2")
            if !w.setFrameUsingName("FullModKontrolPaneli2") || w.frame.width < 400 {
                w.setContentSize(NSSize(width: 1080, height: 720))
                w.center()
            }
            window = w
        }
        // Menü çubuğu uygulamasından "normal" uygulamaya geçiş bir tur sonra oturuyor;
        // pencere hemen gösterilirse bazen arkada kalıyor.
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            fullModLog("panel acildi: frame=\(window.frame) ekran=\(window.screen?.frame ?? .zero) gorunur=\(window.isVisible)")
            if let section { NotificationCenter.default.post(name: .fullModSelectSection, object: section) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        scanner.cancel()
        NSApp.setActivationPolicy(.accessory)
    }

    /// Kısayollar (⌘C/⌘V/⌘W) için asgari ana menü.
    static func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "FullMod'u Gizle", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Düzen")
        edit.addItem(withTitle: "Geri Al", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Yinele", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Kes", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopyala", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Yapıştır", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Tümünü Seç", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let win = NSMenu(title: "Pencere")
        win.addItem(withTitle: "Kapat", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Küçült", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = win
        NSApp.mainMenu = main
    }
}

extension Notification.Name {
    static let fullModSelectSection = Notification.Name("fullModSelectSection")
}

/// Kısa olay günlüğü: ~/Library/Application Support/FullMod/fullmod.log (içerik değil, olaylar).
func fullModLog(_ message: String) {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FullMod")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("fullmod.log")
    let line = "\(Date()) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: file) {
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
    } else {
        try? line.write(to: file, atomically: true, encoding: .utf8)
    }
}

enum PanelSection: String, CaseIterable, Identifiable {
    case overview, memory, disk, cleanup, clipboard, launcher, activity, fan, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Genel Bakış"
        case .memory: return "Bellek"
        case .disk: return "Disk Analizi"
        case .cleanup: return "Temizlik"
        case .clipboard: return "Pano Geçmişi"
        case .launcher: return "Başlatıcı"
        case .activity: return "Etkinlik Kaydı"
        case .fan: return "Fan ve Sıcaklık"
        case .settings: return "Ayarlar"
        }
    }
    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .cleanup: return "sparkles"
        case .clipboard: return "doc.on.clipboard"
        case .launcher: return "play.rectangle"
        case .activity: return "list.bullet.clipboard"
        case .fan: return "fanblades"
        case .settings: return "gearshape"
        }
    }
}

// MARK: - Kök görünüm

struct RootView: View {
    @ObservedObject var metrics: Metrics
    let clipboard: ClipboardManager
    @ObservedObject var scanner: DiskScanner
    @ObservedObject var cleaner: Cleaner
    @ObservedObject var launcher: Launcher
    @State private var section: PanelSection?

    init(metrics: Metrics, clipboard: ClipboardManager, scanner: DiskScanner, cleaner: Cleaner, launcher: Launcher, initial: PanelSection) {
        self.metrics = metrics; self.clipboard = clipboard; self.scanner = scanner; self.cleaner = cleaner; self.launcher = launcher
        _section = State(initialValue: initial)
    }

    var body: some View {
        NavigationSplitView {
            List(PanelSection.allCases, selection: $section) { s in
                Label(s.title, systemImage: s.icon).tag(s)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            Group {
                switch section ?? .overview {
                case .overview: OverviewView(metrics: metrics)
                case .memory: MemoryView(metrics: metrics)
                case .disk: DiskView(scanner: scanner)
                case .cleanup: CleanupView(cleaner: cleaner)
                case .clipboard: ClipboardView(clipboard: clipboard)
                case .launcher: LauncherView(launcher: launcher)
                case .activity: ActivityView(recorder: ActivityRecorder.shared)
                case .fan: FanView(metrics: metrics)
                case .settings: SettingsView(metrics: metrics)
                }
            }
            .frame(maxWidth: 1240, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: .fullModSelectSection)) { note in
            if let s = note.object as? PanelSection { section = s }
        }
        .onChange(of: section) { s in metrics.visibleSection = s ?? .overview }
        .onAppear { metrics.visibleSection = section ?? .overview }
    }
}

// MARK: - Ortak parçalar

struct Card<Content: View>: View {
    let title: String
    var value: String = ""
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(value).font(.system(.title3, design: .rounded).monospacedDigit()).foregroundStyle(.secondary)
            }
            content
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
    }
}

/// Zaman grafiği: sağa yaslı, boş kısım solda kalır.
struct HistoryChart: View {
    let series: [(name: String, values: [Double], color: Color)]
    var ceiling: Double = 1
    var unit: String = ""
    var height: CGFloat = 120

    private struct Point: Identifiable { let id: Int; let x: Int; let y: Double; let name: String }

    private var points: [Point] {
        var out: [Point] = []
        for s in series {
            let offset = History.capacity - s.values.count
            for (i, v) in s.values.enumerated() { out.append(Point(id: out.count, x: offset + i, y: min(ceiling, max(0, v)), name: s.name)) }
        }
        return out
    }

    var body: some View {
        Chart(points) { p in
            AreaMark(x: .value("t", p.x), y: .value("v", p.y))
                .foregroundStyle(by: .value("Seri", p.name))
                .opacity(0.18)
                .interpolationMethod(.monotone)
            LineMark(x: .value("t", p.x), y: .value("v", p.y))
                .foregroundStyle(by: .value("Seri", p.name))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
        .chartXScale(domain: 0...History.capacity)
        .chartYScale(domain: 0...max(ceiling, 0.001))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(ceiling <= 1 ? "%\(Int(d * 100))" : "\(Int(d))\(unit)").font(.caption2) }
                }
            }
        }
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .frame(height: height)
    }
}

struct StatRow: View {
    let label: String
    let value: String
    var color: Color = .primary
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(color)
        }
        .font(.callout)
    }
}

func tempColor(_ t: Double) -> Color { t >= 90 ? .red : t >= 75 ? .orange : .primary }
func speedCeiling(_ arrays: [[Double]]) -> Double { max(102_400, arrays.map { $0.max() ?? 0 }.max() ?? 0) }
