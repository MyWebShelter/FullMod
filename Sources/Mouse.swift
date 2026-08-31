import AppKit
import ApplicationServices

/// Fare düzeltmeleri (eski "Fare" uygulamasından taşındı):
///  1. Fare tekerleği ters: yalnızca kesikli tekerlek olayları çevrilir, trackpad'e dokunulmaz.
///  2. Kırmızı çarpı: basılan pencere uygulamanın son penceresiyse uygulama kapatılır (Finder hariç).
/// İkisi de Erişilebilirlik izni ister; izin yoksa sessizce bekler, gelince kurulur.
final class MouseTweaks {
    static var shared: MouseTweaks?

    private let defaults = UserDefaults.standard
    private var tap: CFMachPort?
    private var retry: Timer?

    var reverseScroll: Bool {
        get { defaults.object(forKey: "mouseReverseScroll") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mouseReverseScroll") }
    }
    var closeQuits: Bool {
        get { defaults.object(forKey: "mouseCloseQuits") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mouseCloseQuits") }
    }
    /// Kırmızı çarpıyla kapatılmayacak uygulamalar.
    var quitExcluded: [String] {
        defaults.array(forKey: "mouseQuitExcluded") as? [String] ?? ["com.apple.finder"]
    }

    var isActive: Bool { tap != nil }
    static var isTrusted: Bool { AXIsProcessTrusted() }

    init() {
        MouseTweaks.shared = self
        importFareSettings()
    }

    /// Eski Fare uygulamasının ayarı varsa bir kez devralınır.
    private func importFareSettings() {
        guard defaults.object(forKey: "mouseReverseScroll") == nil else { return }
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fare/ayar.json")
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let value = json["reverseScroll"] as? Bool { reverseScroll = value }
        if let value = json["closeQuits"] as? Bool { closeQuits = value }
        if let list = json["quitExcluded"] as? [String] { defaults.set(list, forKey: "mouseQuitExcluded") }
    }

    func start() {
        install()
        retry = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.install() }
        retry?.tolerance = 3
    }

    static func askPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func install() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = (1 << CGEventType.scrollWheel.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                              eventsOfInterest: mask,
                                              callback: { _, type, event, _ in
                                                  MouseTweaks.shared?.handle(type, event) ?? Unmanaged.passUnretained(event)
                                              },
                                              userInfo: nil) else { return }
        tap = created
        let source = CFMachPortCreateRunLoopSource(nil, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        retry?.invalidate()
        retry = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type == .scrollWheel {
            // Kesikli olaylar fareden gelir; trackpad ve Magic Mouse sürekli olay üretir, onlara dokunma.
            if reverseScroll, event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 {
                flip(event, .scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
                flip(event, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
            }
        } else if type == .leftMouseDown, closeQuits {
            let point = event.location
            DispatchQueue.main.async { [weak self] in self?.checkCloseButton(at: point) }
        }
        return Unmanaged.passUnretained(event)
    }

    private func flip(_ event: CGEvent, _ a: CGEventField, _ b: CGEventField, _ c: CGEventField) {
        event.setIntegerValueField(a, value: -event.getIntegerValueField(a))
        event.setIntegerValueField(b, value: -event.getIntegerValueField(b))
        event.setDoubleValueField(c, value: -event.getDoubleValueField(c))
    }

    /// Tıklanan öğe bir pencerenin kapatma düğmesiyse ve 0,7 sn sonra o uygulamanın penceresi kalmadıysa çıkılır.
    private func checkCloseButton(at point: CGPoint) {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success,
              let element else { return }
        var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
              (subrole as? String) == "AXCloseButton" else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        // Kendimiz hariç: Kontrol Paneli kapanınca FullMod'un kendini kapatmaması gerekir.
        guard pid != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
              let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier,
              !quitExcluded.contains(bundleID) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.closeQuits, !app.isTerminated else { return }
            var windows: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows)
            if ((windows as? [AXUIElement])?.count ?? 0) == 0 { app.terminate() }
        }
    }
}
