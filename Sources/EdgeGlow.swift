import AppKit
import CoreImage
import QuartzCore

/// Ekranın kenarlarına yumuşak, nefes alır gibi parlayan bir çerçeve çizer.
/// Pencere tıklamaları geçirir, tüm masaüstlerinde ve tam ekran uygulamaların üstünde durur.
final class EdgeGlowController {
    /// Belirip kaybolma süresi. Anlık açılıp kapanması rahatsız ediciydi.
    private let fadeDuration: TimeInterval = 1.0

    private var windows: [NSWindow] = []
    /// Hedeflenen renk; nil ise çerçeve gizleniyor demek.
    private var color: NSColor?
    /// Pencerelerin hâlihazırda çizili olduğu renk.
    private var built: NSColor?
    /// Yarıda kalan bir geçişin tamamlanma bloğunu geçersiz kılmak için.
    private var fadeToken = 0

    init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
    }

    /// Verilen renkte çerçeveyi yumuşakça belirtir. Aynı renk zaten hedefteyse
    /// hiçbir şey yapmaz (yoksa her yenilemede geçiş baştan başlardı).
    func show(_ newColor: NSColor) {
        guard color != newColor else { return }
        color = newColor

        if let built, built != newColor {
            // Renk değişimi: önce mevcut renk sönsün, sonra yenisi doğsun.
            fade(to: 0) { [weak self] in
                guard let self, self.color == newColor else { return }
                self.teardown()
                self.build(newColor)
                self.fade(to: 1)
            }
        } else {
            if built == nil { build(newColor) }
            fade(to: 1)
        }
    }

    func hide() {
        guard color != nil else { return }
        color = nil
        fade(to: 0) { [weak self] in self?.teardown() }
    }

    @objc private func screensChanged() {
        guard let color else { return }
        // Ekran düzeni değişti: pencereleri yeniden kur, görünürlüğü koru.
        let alpha = windows.first?.alphaValue ?? 0
        teardown()
        build(color)
        for window in windows { window.alphaValue = alpha }
        fade(to: 1)
    }

    /// Pencereleri şeffaf olarak kurar; görünürlüğü `fade(to:)` verir.
    private func build(_ color: NSColor) {
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame,
                                  styleMask: .borderless,
                                  backing: .buffered,
                                  defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            // Menü çubuğunun ve tam ekran pencerelerin üstünde kalsın.
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                         .stationary, .ignoresCycle]
            window.contentView = GlowView(color: color)
            window.setFrame(screen.frame, display: true)
            window.alphaValue = 0
            window.orderFrontRegardless()
            windows.append(window)
        }
        built = color
    }

    /// Pencere opaklığını hedefe yumuşatarak taşır. Yarı yolda yön değişirse
    /// süre kalan yola göre kısalır, böylece geçiş zıplamaz.
    private func fade(to alpha: CGFloat, then completion: (() -> Void)? = nil) {
        fadeToken += 1
        let token = fadeToken

        guard let current = windows.first?.alphaValue else {
            completion?()
            return
        }
        guard abs(current - alpha) > 0.001 else {
            completion?()
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = fadeDuration * Double(abs(alpha - current))
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for window in windows { window.animator().alphaValue = alpha }
        }, completionHandler: { [weak self] in
            // Bu geçiş bitmeden yenisi başladıysa devamını çalıştırma.
            guard let self, self.fadeToken == token else { return }
            completion?()
        })
    }

    private func teardown() {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        built = nil
    }
}

// MARK: - Çizim

private final class GlowView: NSView {
    /// Çerçevenin ekran kenarından içeri doğru yayıldığı kalınlık.
    private let hazeWidth: CGFloat = 46
    private let coreWidth: CGFloat = 3
    private let cornerRadius: CGFloat = 26

    private let container = CALayer()
    private let haze = CALayer()
    private let core = CAShapeLayer()
    private let color: NSColor

    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)

        wantsLayer = true
        layer?.masksToBounds = true

        haze.contentsGravity = .resize
        haze.magnificationFilter = .linear

        // İnce, keskin kenar çizgisi: çerçeveye net bir sınır verir.
        core.fillColor = nil
        core.strokeColor = color.cgColor
        core.lineWidth = coreWidth
        core.shadowColor = color.cgColor
        core.shadowOpacity = 1
        core.shadowRadius = 10
        core.shadowOffset = .zero

        container.addSublayer(haze)
        container.addSublayer(core)
        layer?.addSublayer(container)

        startPulse()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // Katman geometrisini animasyonsuz güncelle.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = bounds
        haze.frame = bounds
        core.frame = bounds
        core.path = CGPath(roundedRect: bounds.insetBy(dx: coreWidth / 2, dy: coreWidth / 2),
                           cornerWidth: cornerRadius,
                           cornerHeight: cornerRadius,
                           transform: nil)
        haze.contents = GlowView.hazeImage(size: bounds.size,
                                           width: hazeWidth,
                                           radius: cornerRadius,
                                           color: color)
        CATransaction.commit()
    }

    /// Kenar boyunca uzanan bandı çizip Gauss bulanıklığından geçirir; içeri doğru
    /// yumuşayan halo böyle oluşur. Bir kez üretilir, katman gerekirse ölçekler.
    static func hazeImage(size: CGSize, width: CGFloat, radius: CGFloat, color: NSColor) -> CGImage? {
        let pixels = CGSize(width: size.width.rounded(), height: size.height.rounded())
        guard pixels.width > 2 * width, pixels.height > 2 * width else { return nil }

        guard let context = CGContext(data: nil,
                                      width: Int(pixels.width),
                                      height: Int(pixels.height),
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let band = CGRect(origin: .zero, size: pixels).insetBy(dx: width / 2, dy: width / 2)
        context.setStrokeColor(color.withAlphaComponent(0.75).cgColor)
        context.setLineWidth(width)
        context.addPath(CGPath(roundedRect: band,
                               cornerWidth: radius + width / 2,
                               cornerHeight: radius + width / 2,
                               transform: nil))
        context.strokePath()

        guard let base = context.makeImage() else { return nil }
        let image = CIImage(cgImage: base)
        // clamped → kenarlarda sönmesin; crop → boyut aynı kalsın.
        let blurred = image
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(width) * 0.42)
            .cropped(to: image.extent)
        return CIContext(options: [.useSoftwareRenderer: false])
            .createCGImage(blurred, from: image.extent)
    }

    /// Yumuşak nefes alma efekti: sönüp parlayan opaklık.
    private func startPulse() {
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.45
        pulse.toValue = 1.0
        pulse.duration = 1.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        container.add(pulse, forKey: "pulse")
    }
}
