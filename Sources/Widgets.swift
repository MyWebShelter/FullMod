import AppKit

/// Menü çubuğu öğesinin çizim biçimi. Stats'taki widget'ların karşılığı:
/// "mini" (üstte küçük etiket, altta değer), "speed" (iki satır ok + hız),
/// "battery" (pil simgesi + yüzde).
enum WidgetStyle: Equatable {
    case mini(label: String, value: String, color: NSColor)
    case speed(download: Double, upload: Double)
    case battery(percent: Int, charging: Bool, plugged: Bool, color: NSColor)
    case icon(symbol: String)
}

/// Menü çubuğu widget'ını çizen görünüm; hiyerarşiye eklenmez, her yenilemede bir resme
/// çizilir (ModuleItem.setStyle). Renkler çizim anında çözülür, açık/koyu temaya uyar.
final class WidgetView: NSView {
    var style: WidgetStyle = .mini(label: "", value: "—", color: .labelColor) {
        didSet { needsDisplay = true }
    }

    static let miniLabelFont = NSFont.systemFont(ofSize: 7, weight: .medium)
    static let miniValueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    static let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    static let batteryFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)

    /// Sabit genişlikler: değer değiştikçe öğe sağa sola oynamasın.
    var preferredWidth: CGFloat {
        switch style {
        case let .mini(label, value, _):
            let w = max(Self.width(label, Self.miniLabelFont), Self.width(value, Self.miniValueFont))
            return max(26, ceil(w) + 6)
        case .speed:
            return 58
        case let .battery(percent, _, _, _):
            return ceil(Self.width("\(percent)%", Self.batteryFont)) + 28
        case .icon:
            return 26
        }
    }

    private static func width(_ text: String, _ font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        switch style {
        case let .mini(label, value, color):
            let labelAttrs: [NSAttributedString.Key: Any] = [.font: Self.miniLabelFont,
                                                             .foregroundColor: NSColor.secondaryLabelColor]
            let valueAttrs: [NSAttributedString.Key: Any] = [.font: Self.miniValueFont,
                                                             .foregroundColor: color]
            let labelSize = (label as NSString).size(withAttributes: labelAttrs)
            let valueSize = (value as NSString).size(withAttributes: valueAttrs)
            let total = labelSize.height + valueSize.height - 3
            let top = b.midY + total / 2
            (label as NSString).draw(at: NSPoint(x: b.midX - labelSize.width / 2, y: top - labelSize.height + 1),
                                     withAttributes: labelAttrs)
            (value as NSString).draw(at: NSPoint(x: b.midX - valueSize.width / 2,
                                                 y: top - labelSize.height - valueSize.height + 3),
                                     withAttributes: valueAttrs)

        case let .speed(download, upload):
            // Üst satır yükleme (kırmızı ok), alt satır indirme (mavi ok); Stats düzeni.
            let rows: [(Double, NSColor, Bool)] = [(upload, .systemRed, true), (download, .systemBlue, false)]
            let rowHeight: CGFloat = 10
            let top = b.midY + rowHeight
            for (index, row) in rows.enumerated() {
                let y = top - CGFloat(index + 1) * rowHeight
                let active = row.0 >= 1024
                let arrowColor = active ? row.1 : NSColor.tertiaryLabelColor
                let arrow = NSBezierPath()
                let ax: CGFloat = 4, ay = y + 2
                if row.2 {
                    arrow.move(to: NSPoint(x: ax, y: ay)); arrow.line(to: NSPoint(x: ax + 6, y: ay))
                    arrow.line(to: NSPoint(x: ax + 3, y: ay + 6))
                } else {
                    arrow.move(to: NSPoint(x: ax, y: ay + 6)); arrow.line(to: NSPoint(x: ax + 6, y: ay + 6))
                    arrow.line(to: NSPoint(x: ax + 3, y: ay))
                }
                arrow.close()
                arrowColor.setFill()
                arrow.fill()

                let text = row.0.readableSpeed
                let attrs: [NSAttributedString.Key: Any] = [.font: Self.speedFont,
                                                            .foregroundColor: NSColor.labelColor]
                let size = (text as NSString).size(withAttributes: attrs)
                (text as NSString).draw(at: NSPoint(x: b.maxX - 3 - size.width, y: y - 1), withAttributes: attrs)
            }

        case let .icon(symbol):
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) else { return }
            let tinted = image.copy() as! NSImage
            tinted.isTemplate = false
            let size = image.size
            let rect = NSRect(x: b.midX - size.width / 2, y: b.midY - size.height / 2, width: size.width, height: size.height)
            // Şablon simgeyi metin rengiyle boya.
            NSGraphicsContext.saveGraphicsState()
            image.draw(in: rect)
            NSColor.labelColor.setFill()
            rect.fill(using: .sourceIn)
            NSGraphicsContext.restoreGraphicsState()

        case let .battery(percent, charging, plugged, color):
            let text = "\(percent)%"
            let attrs: [NSAttributedString.Key: Any] = [.font: Self.batteryFont,
                                                        .foregroundColor: color]
            let size = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: NSPoint(x: 2, y: b.midY - size.height / 2), withAttributes: attrs)

            // Pil gövdesi: 22×11, sağda 2px kutup.
            let bodyWidth: CGFloat = 20, bodyHeight: CGFloat = 11
            let x = b.maxX - 2 - bodyWidth - 2
            let y = b.midY - bodyHeight / 2
            let body = NSRect(x: x, y: y, width: bodyWidth, height: bodyHeight)
            let outline = NSBezierPath(roundedRect: body, xRadius: 2.5, yRadius: 2.5)
            outline.lineWidth = 1
            NSColor.labelColor.withAlphaComponent(0.55).setStroke()
            outline.stroke()
            let cap = NSRect(x: body.maxX + 0.5, y: body.midY - 2, width: 1.5, height: 4)
            NSColor.labelColor.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: cap, xRadius: 0.75, yRadius: 0.75).fill()

            let inner = body.insetBy(dx: 2, dy: 2)
            let fillWidth = max(1, inner.width * CGFloat(min(100, max(0, percent))) / 100)
            let fill = NSRect(x: inner.minX, y: inner.minY, width: fillWidth, height: inner.height)
            color.setFill()
            NSBezierPath(roundedRect: fill, xRadius: 1, yRadius: 1).fill()

            if charging || plugged {
                // Şimşek: arka planla zıt renkte, dolgunun üstünde okunsun.
                let bolt = NSBezierPath()
                let cx = body.midX, cy = body.midY
                bolt.move(to: NSPoint(x: cx + 1, y: cy + 4.5))
                bolt.line(to: NSPoint(x: cx - 2.5, y: cy - 0.5))
                bolt.line(to: NSPoint(x: cx - 0.2, y: cy - 0.5))
                bolt.line(to: NSPoint(x: cx - 1, y: cy - 4.5))
                bolt.line(to: NSPoint(x: cx + 2.5, y: cy + 0.5))
                bolt.line(to: NSPoint(x: cx + 0.2, y: cy + 0.5))
                bolt.close()
                (isDark ? NSColor.black : NSColor.white).withAlphaComponent(0.9).setFill()
                bolt.fill()
            }
        }
    }
}
