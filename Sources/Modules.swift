import AppKit

/// Menü çubuğunda ayrı bir öğe olarak gösterilebilen modüller. Her biri bağımsız
/// açılıp kapanır; sırası allCases sırasıdır (soldan sağa).
enum Module: String, CaseIterable {
    case temperature
    case fan
    case cpu
    case gpu
    case memory
    case disk
    case network
    case battery
    case fps
    case clipboard

    var title: String {
        switch self {
        case .temperature: return "Sıcaklık"
        case .fan: return "Fan"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Bellek"
        case .disk: return "Disk"
        case .network: return "Ağ"
        case .battery: return "Pil"
        case .fps: return "FPS"
        case .clipboard: return "Pano"
        }
    }
}

/// Grafikler için sabit uzunluklu geçmiş; en yeni değer sonda.
struct History {
    static let capacity = 120
    private(set) var values: [Double] = []

    mutating func push(_ value: Double) {
        values.append(value)
        if values.count > Self.capacity { values.removeFirst(values.count - Self.capacity) }
    }

    var last: Double? { values.last }
    var peak: Double { values.max() ?? 0 }

    /// Değerleri verilen tavana göre 0–1'e indirger.
    func normalized(by ceiling: Double) -> [Double] {
        guard ceiling > 0 else { return values.map { _ in 0 } }
        return values.map { min(1, max(0, $0 / ceiling)) }
    }
}

/// Bir modülün menü çubuğu öğesi: widget görünümü + tıklayınca açılan popover.
final class ModuleItem: NSObject, NSPopoverDelegate {
    let module: Module
    let statusItem: NSStatusItem
    let widget = WidgetView()
    let popover = NSPopover()
    let panel = PanelView(frame: NSRect(x: 0, y: 0, width: PanelView.width, height: 100))
    var onClick: ((ModuleItem, NSEvent?) -> Void)?
    var onOpen: ((ModuleItem) -> Void)?

    /// Popover açıkken öğeye tıklanınca önce dışarı tıklama olarak kapanır,
    /// sonra düğme eylemi gelir; hemen yeniden açmasın diye zamanı tutuyoruz.
    private var closedAt: Date?
    /// Menü çubuğu uygulamalarında .transient popover dışarı tıklamayı her zaman
    /// yakalayamıyor (uygulama etkin değil); o yüzden tıklamayı kendimiz izliyoruz.
    private var outsideClick: Any?

    init(module: Module) {
        self.module = module
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        statusItem.autosaveName = "fullmod.\(module.rawValue)"
        guard let button = statusItem.button else { return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = module.title

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let controller = NSViewController()
        controller.view = panel
        popover.contentViewController = controller
    }

    @objc private func clicked() {
        onClick?(self, NSApp.currentEvent)
    }

    /// Widget, düğmenin içine görünüm olarak konmuyor; her yenilemede menü çubuğunun
    /// görünümüyle (açık/koyu) bir resme çizilip düğmeye veriliyor. Böylece AppKit'in
    /// düğme yerleşimi içeriği kaydıramıyor, genişliği de resim belirliyor.
    private var lastStyle: WidgetStyle?
    private var lastAppearance: NSAppearance.Name?

    func setStyle(_ style: WidgetStyle) {
        guard let button = statusItem.button else { return }
        // Değer ve görünüm aynıysa resmi yeniden çizmeye gerek yok.
        let appearance = button.effectiveAppearance.name
        if style == lastStyle, appearance == lastAppearance, button.image != nil { return }
        lastStyle = style
        lastAppearance = appearance
        widget.style = style
        let size = NSSize(width: widget.preferredWidth, height: 22)
        widget.frame = NSRect(origin: .zero, size: size)
        widget.appearance = button.effectiveAppearance
        let image = NSImage(size: size)
        image.lockFocus()
        button.effectiveAppearance.performAsCurrentDrawingAppearance { widget.draw(widget.bounds) }
        image.unlockFocus()
        image.isTemplate = false
        button.image = image
    }

    func togglePopover() {
        if popover.isShown { popover.performClose(nil); return }
        if let closedAt, Date().timeIntervalSince(closedAt) < 0.3 { return }
        guard let button = statusItem.button else { return }
        onOpen?(self)
        popover.contentSize = panel.frame.size
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }

    /// NSPopover paneli kendi kabına 13 pt kenar boşluğuyla koyar ve otomatik boyutlandırma
    /// maskesi verir. Panelin konumuna dokunmuyoruz, yalnız boyutunu değiştiriyoruz; maske
    /// kapalı ki kap büyüdüğünde panel iki kez büyümesin.
    func render(_ model: PanelModel) {
        panel.autoresizingMask = []
        panel.render(model)
        if popover.isShown, popover.contentSize != panel.frame.size {
            popover.contentSize = panel.frame.size
        }
    }

    func popoverDidClose(_ notification: Notification) {
        closedAt = Date()
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
    }

    func remove() {
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
    }
}
