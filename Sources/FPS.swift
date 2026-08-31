import AppKit
import CoreVideo

/// Ekranın kare hızı. İki yol:
///  - CGDisplayStream (Ekran Kaydı izni gerekir): ekranın gerçekten güncellendiği kareler
///    sayılır; boşta 0'a iner, kaydırma/animasyonda ekranın hızına çıkar. Çıktı 8×8 piksel,
///    içerik hiçbir yere yazılmaz, yalnız kare sayısı tutulur.
///  - CVDisplayLink (izin yoksa): vsync sayılır, yani ekranın nominal hızı (sabit görünür).
final class FPSMeter {
    static let shared = FPSMeter()

    private var link: CVDisplayLink?
    private var stream: CGDisplayStream?
    private let queue = DispatchQueue(label: "com.fullmod.fps")
    private var lock = os_unfair_lock()
    private var frames = 0
    private var since = Date()
    private(set) var current: Double?
    /// Ekranın nominal (en yüksek) yenileme hızı.
    private(set) var nominal: Double = 60
    private(set) var displayName = "Ekran"
    private var displayID: CGDirectDisplayID = CGMainDisplayID()

    private init() {}

    /// İmlecin bulunduğu ekran; iki ekranda "ana ekran" 60 Hz'lik harici monitör olabiliyor.
    private static func displayUnderCursor() -> (CGDirectDisplayID, NSScreen?) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) } ?? CGMainDisplayID()
        return (id, screen)
    }

    var hasScreenAccess: Bool { CGPreflightScreenCaptureAccess() }
    var usesScreenStream: Bool { stream != nil }
    var isRunning: Bool { stream != nil || link != nil }

    func requestScreenAccess() {
        CGRequestScreenCaptureAccess()
    }

    private func tick() {
        os_unfair_lock_lock(&lock)
        frames += 1
        os_unfair_lock_unlock(&lock)
    }

    func start() {
        // İmleç başka ekrana geçtiyse sayaç o ekrana taşınır.
        let (id, _) = Self.displayUnderCursor()
        if id != displayID, isRunning { stop() }
        displayID = id
        updateDisplayInfo()
        // İzin sonradan gelirse vsync sayacından gerçek sayaca geç.
        if stream == nil, hasScreenAccess, startStream() {
            if let link { CVDisplayLinkStop(link); self.link = nil }
            return
        }
        guard stream == nil, link == nil else { return }
        var created: CVDisplayLink?
        CVDisplayLinkCreateWithCGDisplay(displayID, &created)
        guard let created else { return }
        CVDisplayLinkSetOutputHandler(created) { [weak self] _, _, _, _, _ in
            self?.tick()
            return kCVReturnSuccess
        }
        CVDisplayLinkStart(created)
        link = created
    }

    private func startStream() -> Bool {
        let properties: [CFString: Any] = [
            CGDisplayStream.showCursor: false,
            CGDisplayStream.minimumFrameTime: 0,
        ]
        guard let created = CGDisplayStream(dispatchQueueDisplay: displayID, outputWidth: 8, outputHeight: 8,
                                            pixelFormat: Int32(kCVPixelFormatType_32BGRA),
                                            properties: properties as CFDictionary, queue: queue,
                                            handler: { [weak self] status, _, _, _ in
                                                if status == .frameComplete { self?.tick() }
                                            }) else { return false }
        guard created.start() == .success else { return false }
        stream = created
        return true
    }

    func stop() {
        if let link { CVDisplayLinkStop(link) }
        link = nil
        stream?.stop()
        stream = nil
        current = nil
    }

    /// Son okumadan bu yana sayılan kare / geçen süre.
    func read() -> Double? {
        guard isRunning else { return nil }
        os_unfair_lock_lock(&lock)
        let count = frames
        frames = 0
        os_unfair_lock_unlock(&lock)
        let now = Date()
        let elapsed = now.timeIntervalSince(since)
        since = now
        guard elapsed > 0.2 else { return current }
        current = Double(count) / elapsed
        return current
    }

    func updateDisplayInfo() {
        let (display, screen) = Self.displayUnderCursor()
        if let mode = CGDisplayCopyDisplayMode(display), mode.refreshRate > 0 {
            nominal = mode.refreshRate
        } else if let screen, #available(macOS 12.0, *) {
            nominal = 1 / max(screen.minimumRefreshInterval, 1.0 / 240)
        }
        if let screen { displayName = screen.localizedName }
    }
}
