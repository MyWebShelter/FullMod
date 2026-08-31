import SwiftUI
import Combine

/// Kontrol Paneli'nin baktığı canlı veri. AppDelegate her ölçüm turunda (yalnız pencere
/// açıkken) doldurur; ayar değişiklikleri de buradaki eylemler üzerinden AppDelegate'e gider.
final class Metrics: ObservableObject {
    @Published var cpu: CPUUsage?
    @Published var memory: MemoryUsage?
    @Published var gpu: GPUUsage?
    @Published var disk: DiskUsage?
    @Published var diskActivity: DiskActivity?
    @Published var network: NetworkThroughput?
    @Published var battery: BatteryState?
    @Published var fps: Double?
    @Published var snapshot = Snapshot()
    @Published var processes: [ProcessSample] = []
    @Published var histories: [String: [Double]] = [:]

    @Published var interval: TimeInterval = 2
    @Published var fanMode: FanMode = .auto
    @Published var fanRule: FanRule = .off
    @Published var ruleStep: FanMode = .auto
    @Published var helperInstalled = false
    @Published var enabledModules: Set<Module> = []
    @Published var colorful = true
    @Published var glowEnabled = true
    @Published var glowSmart = true
    @Published var reverseScroll = true
    @Published var closeQuits = true
    @Published var loginEnabled = false
    @Published var theme = "system"
    @Published var accessibilityTrusted = false
    /// Pencerede açık olan bölüm; yalnız onun ihtiyacı olan veri yayınlanır (CPU tasarrufu).
    var visibleSection: PanelSection = .overview { didSet { if oldValue != visibleSection { actions.sectionChanged() } } }

    struct Actions {
        var toggleModule: (Module) -> Void = { _ in }
        var setInterval: (TimeInterval) -> Void = { _ in }
        var setFanMode: (FanMode) -> Void = { _ in }
        var setFanRule: (FanRule) -> Void = { _ in }
        var setColorful: (Bool) -> Void = { _ in }
        var setGlow: (Bool) -> Void = { _ in }
        var setGlowSmart: (Bool) -> Void = { _ in }
        var setReverseScroll: (Bool) -> Void = { _ in }
        var setCloseQuits: (Bool) -> Void = { _ in }
        var setLogin: (Bool) -> Void = { _ in }
        var setTheme: (String) -> Void = { _ in }
        var installHelper: () -> Void = {}
        var uninstallHelper: () -> Void = {}
        var askAccessibility: () -> Void = {}
        var sectionChanged: () -> Void = {}
    }
    var actions = Actions()

    func series(_ key: String) -> [Double] { histories[key] ?? [] }
}

extension Double {
    var percentText: String { "%\(Int((self * 100).rounded()))" }
}
