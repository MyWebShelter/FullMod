import AppKit

/// Popover içeriği. Öğeler yukarıdan aşağıya sıralanır; PanelView hepsini tek
/// draw() içinde çizer (yalnızca fan kademesi denetimi gerçek bir kontroldür).
enum PanelElement {
    case header(title: String, value: String)
    case section(String)
    /// 0–1 aralığında dizi(ler); sağa yaslı, boş kısım solda kalır.
    case chart(series: [[Double]], colors: [NSColor], capacity: Int, legend: [String])
    case bars(groups: [(name: String, values: [Double])])
    case capacity(ratio: Double, left: String, right: String, color: NSColor)
    case row(label: String, value: String, color: NSColor)
    case process(icon: NSImage?, name: String, value: String)
    case note(String)
    case fanControl
}

struct PanelModel {
    var elements: [PanelElement] = []
}

final class PanelView: NSView {
    static let width: CGFloat = 264
    static let inset: CGFloat = 12

    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let headlineFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let sectionFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static let labelFont = NSFont.systemFont(ofSize: 12)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let smallFont = NSFont.systemFont(ofSize: 9)

    private var model = PanelModel()
    let gear = NSButton()
    let fanSegments = NSSegmentedControl()
    var onGear: ((NSButton) -> Void)?
    var onFanMode: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Ayarlar")
        gear.isBordered = false
        gear.imagePosition = .imageOnly
        gear.target = self
        gear.action = #selector(gearPressed)
        gear.toolTip = "Ayarlar"
        addSubview(gear)

        fanSegments.segmentStyle = .rounded
        fanSegments.controlSize = .small
        fanSegments.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        fanSegments.trackingMode = .selectOne
        fanSegments.target = self
        fanSegments.action = #selector(fanChanged)
        fanSegments.isHidden = true
        addSubview(fanSegments)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func gearPressed() { onGear?(gear) }
    @objc private func fanChanged() { onFanMode?(fanSegments.selectedSegment) }

    private static func height(of element: PanelElement) -> CGFloat {
        switch element {
        case .header: return 30
        case .section: return 26
        case .chart: return 78
        case let .bars(groups): return groups.isEmpty ? 0 : 52
        case .capacity: return 28
        case .row: return 20
        case .process: return 22
        case .note: return 18
        case .fanControl: return 34
        }
    }

    /// Yeni içerikle yeniden çizer; yüksekliği içeriğe göre ayarlar.
    func render(_ model: PanelModel) {
        self.model = model
        let total = model.elements.reduce(0) { $0 + Self.height(of: $1) } + Self.inset
        setFrameSize(NSSize(width: Self.width, height: total))

        // Gerçek kontrolleri yerleştir.
        var y: CGFloat = Self.inset / 2
        fanSegments.isHidden = true
        for element in model.elements {
            let h = Self.height(of: element)
            switch element {
            case .header:
                gear.frame = NSRect(x: Self.width - Self.inset - 18, y: y + 6, width: 18, height: 18)
            case .fanControl:
                fanSegments.isHidden = false
                fanSegments.frame = NSRect(x: Self.inset, y: y + 4, width: Self.width - 2 * Self.inset, height: 24)
            default: break
            }
            y += h
        }
        needsDisplay = true
    }

    // MARK: - Çizim

    private func draw(_ text: String, font: NSFont, color: NSColor, x: CGFloat, y: CGFloat,
                      align: NSTextAlignment = .left, maxWidth: CGFloat = .infinity) -> NSSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var size = (text as NSString).size(withAttributes: attrs)
        var shown = text
        // Uzun süreç adlarını kırp.
        while size.width > maxWidth, shown.count > 3 {
            shown = String(shown.dropLast(2)) + "…"
            size = (shown as NSString).size(withAttributes: attrs)
        }
        let originX = align == .right ? x - size.width : x
        (shown as NSString).draw(at: NSPoint(x: originX, y: y), withAttributes: attrs)
        return size
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset = Self.inset
        let width = Self.width
        let right = width - inset
        var y: CGFloat = inset / 2

        for element in model.elements {
            let h = Self.height(of: element)
            switch element {
            case let .header(title, value):
                _ = draw(title, font: Self.titleFont, color: .labelColor, x: inset, y: y + 7)
                _ = draw(value, font: Self.headlineFont, color: .secondaryLabelColor,
                         x: right - 26, y: y + 8, align: .right)

            case let .section(title):
                NSColor.labelColor.withAlphaComponent(0.08).setFill()
                NSRect(x: inset, y: y + 4, width: width - 2 * inset, height: 1).fill()
                _ = draw(title, font: Self.sectionFont, color: .secondaryLabelColor, x: inset, y: y + 9)

            case let .chart(series, colors, capacity, legend):
                let box = NSRect(x: inset, y: y + 2, width: width - 2 * inset, height: h - 8)
                drawChart(series: series, colors: colors, capacity: capacity, legend: legend, in: box)

            case let .bars(groups):
                drawBars(groups: groups, in: NSRect(x: inset, y: y + 2, width: width - 2 * inset, height: h - 6))

            case let .capacity(ratio, left, rightText, color):
                let track = NSRect(x: inset, y: y + 3, width: width - 2 * inset, height: 7)
                NSColor.labelColor.withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: track, xRadius: 3.5, yRadius: 3.5).fill()
                let fill = NSRect(x: track.minX, y: track.minY,
                                  width: max(7, track.width * CGFloat(min(1, max(0, ratio)))), height: track.height)
                color.setFill()
                NSBezierPath(roundedRect: fill, xRadius: 3.5, yRadius: 3.5).fill()
                _ = draw(left, font: Self.smallFont, color: .secondaryLabelColor, x: inset, y: y + 13)
                _ = draw(rightText, font: Self.smallFont, color: .secondaryLabelColor, x: right, y: y + 13, align: .right)

            case let .row(label, value, color):
                _ = draw(label, font: Self.labelFont, color: .secondaryLabelColor, x: inset, y: y + 2)
                _ = draw(value, font: Self.valueFont, color: color, x: right, y: y + 2, align: .right)

            case let .process(icon, name, value):
                let iconRect = NSRect(x: inset, y: y + 3, width: 16, height: 16)
                icon?.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1,
                           respectFlipped: true, hints: nil)
                let valueSize = draw(value, font: Self.valueFont, color: .labelColor, x: right, y: y + 3, align: .right)
                _ = draw(name, font: Self.labelFont, color: .labelColor, x: inset + 22, y: y + 3,
                         maxWidth: right - valueSize.width - inset - 30)

            case let .note(text):
                _ = draw(text, font: Self.smallFont, color: .tertiaryLabelColor, x: inset, y: y + 2)

            case .fanControl:
                break
            }
            y += h
        }
    }

    private func drawChart(series: [[Double]], colors: [NSColor], capacity: Int, legend: [String], in box: NSRect) {
        let path = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(0.08).setStroke()
        path.lineWidth = 1
        path.stroke()

        // Yatay kılavuz: %25, %50, %75.
        let plot = box.insetBy(dx: 1, dy: 1)
        for fraction in [0.25, 0.5, 0.75] {
            let gy = plot.maxY - plot.height * CGFloat(fraction)
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSRect(x: plot.minX, y: gy, width: plot.width, height: 1).fill()
        }

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let n = max(2, capacity)
        let step = plot.width / CGFloat(n - 1)
        for (index, values) in series.enumerated() where values.count > 1 {
            let color = colors.indices.contains(index) ? colors[index] : NSColor.controlAccentColor
            let offset = n - values.count
            func point(_ i: Int) -> NSPoint {
                let v = CGFloat(min(1, max(0, values[i])))
                return NSPoint(x: plot.minX + CGFloat(offset + i) * step,
                               y: plot.maxY - 1 - (plot.height - 2) * v)
            }
            let line = NSBezierPath()
            line.move(to: point(0))
            for i in 1..<values.count { line.line(to: point(i)) }

            let area = line.copy() as! NSBezierPath
            area.line(to: NSPoint(x: point(values.count - 1).x, y: plot.maxY))
            area.line(to: NSPoint(x: point(0).x, y: plot.maxY))
            area.close()
            NSGradient(starting: color.withAlphaComponent(0.35), ending: color.withAlphaComponent(0.02))?
                .draw(in: area, angle: -90)

            line.lineWidth = 1.5
            line.lineJoinStyle = .round
            color.setStroke()
            line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Sağ üstte küçük açıklama.
        var x = box.maxX - 6
        for (index, text) in legend.enumerated().reversed() {
            let color = colors.indices.contains(index) ? colors[index] : NSColor.controlAccentColor
            let size = draw(text, font: Self.smallFont, color: .secondaryLabelColor, x: x, y: box.minY + 4, align: .right)
            x -= size.width + 4
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x - 5, y: box.minY + 8, width: 5, height: 5)).fill()
            x -= 11
        }
    }

    /// Çekirdek başına ince dikey çubuklar; kümeler ayrı ayrı, altında adı.
    private func drawBars(groups: [(name: String, values: [Double])], in box: NSRect) {
        let barWidth: CGFloat = 6, gap: CGFloat = 3, groupGap: CGFloat = 14
        let barHeight = box.height - 14
        var x = box.minX
        for group in groups {
            let groupWidth = CGFloat(group.values.count) * (barWidth + gap) - gap
            for (i, value) in group.values.enumerated() {
                let bx = x + CGFloat(i) * (barWidth + gap)
                let track = NSRect(x: bx, y: box.minY, width: barWidth, height: barHeight)
                NSColor.labelColor.withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
                let v = CGFloat(min(1, max(0, value)))
                let fh = max(2, barHeight * v)
                let fill = NSRect(x: bx, y: box.minY + barHeight - fh, width: barWidth, height: fh)
                (v > 0.8 ? NSColor.systemRed : v > 0.5 ? NSColor.systemOrange : NSColor.controlAccentColor).setFill()
                NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
            }
            _ = draw(group.name, font: Self.smallFont, color: .tertiaryLabelColor, x: x, y: box.minY + barHeight + 2)
            x += groupWidth + groupGap
        }
    }
}
