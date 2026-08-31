import Foundation
import IOKit

// Apple Silicon'da sıcaklık sensörleri SMC yerine IOHIDEventSystem üzerinden okunur.
// Bu API belgelenmemiş ama salt-okunurdur ve root gerektirmez.

private typealias IOHIDEventSystemClientRef = UnsafeMutableRawPointer
private typealias IOHIDServiceClientRef = UnsafeMutableRawPointer
private typealias IOHIDEventRef = UnsafeMutableRawPointer

@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> IOHIDEventSystemClientRef?

@_silgen_name("IOHIDEventSystemClientSetMatching")
@discardableResult
private func IOHIDEventSystemClientSetMatching(_ client: IOHIDEventSystemClientRef?,
                                               _ matching: CFDictionary?) -> Int32

@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ client: IOHIDEventSystemClientRef?) -> Unmanaged<CFArray>?

@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ service: IOHIDServiceClientRef?,
                                            _ key: CFString) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ service: IOHIDServiceClientRef?,
                                         _ type: Int64,
                                         _ options: Int32,
                                         _ timeout: Int64) -> IOHIDEventRef?

@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ event: IOHIDEventRef?, _ field: Int32) -> Double

private let kHIDPageAppleVendor = 0xff00
private let kHIDUsageAppleVendorTemperatureSensor = 0x0005
private let kIOHIDEventTypeTemperature: Int64 = 15

// MARK: - Modeller

struct TemperatureReading {
    let name: String
    let celsius: Double
}

struct FanReading {
    let index: Int
    let rpm: Double
    let minRPM: Double?
    let maxRPM: Double?
    let targetRPM: Double?

    /// Fanın min–max aralığındaki yüzdesel konumu (0–1).
    var load: Double? {
        guard let min = minRPM, let max = maxRPM, max > min else { return nil }
        return Swift.max(0, Swift.min(1, (rpm - min) / (max - min)))
    }
}

struct Snapshot {
    var temperatures: [TemperatureReading] = []
    var fans: [FanReading] = []
    var systemPowerWatts: Double?

    /// "tcal" bir kalibrasyon referansıdır, gerçek sıcaklık değil (sabit ~51.8 okur).
    /// Listede görünsün ama hiçbir ortalama/maksimuma karışmasın.
    private static func isCalibration(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("tcal")
    }

    /// İsim eşleşmesine göre en yüksek sıcaklığı döndürür.
    private func peak(matching predicate: (String) -> Bool) -> Double? {
        temperatures
            .filter { !Snapshot.isCalibration($0.name) && predicate($0.name) }
            .map(\.celsius)
            .max()
    }

    /// Çip (SoC) die sıcaklığı. M4/M5'te "PMU tdieN", M1–M3'te "… MTR Temp Sensor",
    /// Intel'de "CPU …" olarak adlandırılır.
    var chip: Double? {
        peak {
            $0.contains("tdie") || $0.contains("MTR Temp Sensor")
                || $0.hasPrefix("pACC") || $0.hasPrefix("eACC")
                || $0.contains("CPU") || $0.contains("SOC") || $0.contains("GPU")
        }
    }

    /// Çipin çevresindeki kart sensörleri.
    var board: Double? {
        peak { $0.contains("tdev") }
    }

    var ssd: Double? {
        peak { $0.contains("NAND") || $0.contains("SSD") }
    }

    var battery: Double? {
        peak { $0.localizedCaseInsensitiveContains("battery") || $0.localizedCaseInsensitiveContains("gas gauge") }
    }

    /// Menü çubuğunda gösterilecek ana değer.
    var headline: Double? {
        chip ?? temperatures.filter { !Snapshot.isCalibration($0.name) }.map(\.celsius).max()
    }
}

// MARK: - Okuyucu

final class SensorReader {
    static let shared = SensorReader()

    private let client: IOHIDEventSystemClientRef?
    private var services: [IOHIDServiceClientRef] = []
    private var names: [String] = []
    private let fanCount: Int

    private init() {
        client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)

        let matching: [String: Any] = [
            "PrimaryUsagePage": kHIDPageAppleVendor,
            "PrimaryUsage": kHIDUsageAppleVendorTemperatureSensor,
        ]
        IOHIDEventSystemClientSetMatching(client, matching as CFDictionary)

        if let array = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() as? [AnyObject] {
            for item in array {
                let service = Unmanaged.passUnretained(item).toOpaque()
                let name = (IOHIDServiceClientCopyProperty(service, "Product" as CFString)?
                    .takeRetainedValue() as? String) ?? "Bilinmeyen"
                services.append(service)
                names.append(name)
            }
        }

        // Fan sayısı sabittir, bir kez okumak yeterli.
        fanCount = Int(SMC.shared.readNumber("FNum") ?? 0)

        // SMC'deki çekirdek (Tp = performans, Te = verimlilik) ve GPU (Tg) sıcaklık anahtarları.
        // SMC okuması HID'den ~6 kat hızlı; menü çubuğundaki çip değeri buradan gelir.
        for key in SMC.shared.allKeys() {
            guard key.hasPrefix("Tp") || key.hasPrefix("Te") || key.hasPrefix("Tg"),
                  let value = SMC.shared.readNumber(key), value > 1, value < 150 else { continue }
            if key.hasPrefix("Tg") { gpuKeys.append(key) } else { coreKeys.append(key) }
        }
    }

    private var coreKeys: [String] = []
    private var gpuKeys: [String] = []

    private func readSMCTemperatures(_ keys: [String], label: String, into snapshot: inout Snapshot) {
        for key in keys {
            guard let value = SMC.shared.readNumber(key), value > 1, value < 150 else { continue }
            snapshot.temperatures.append(TemperatureReading(name: "\(label) \(key)", celsius: value))
        }
    }

    var detectedFanCount: Int { fanCount }

    enum Detail { case headline, summary, all }

    /// Yalnızca menü çubuğundaki değeri (çip sıcaklığı) veren sensörler.
    private lazy var headlineIndices: [Int] = names.indices.filter { index in
        let n = names[index]
        return n.contains("tdie") || n.contains("MTR Temp Sensor") || n.hasPrefix("pACC") || n.hasPrefix("eACC")
            || n.contains("CPU") || n.contains("SOC") || n.contains("GPU")
    }

    /// Çip / kart / SSD / pil özetine giren sensörler. Her sensörü okumak ~0,4 ms,
    /// yüz küsur sensörde 45 ms ediyor; o yüzden tam liste yalnızca istendiğinde okunur.
    private lazy var summaryIndices: [Int] = names.indices.filter { index in
        let n = names[index]
        return headlineIndices.contains(index) || n.contains("tdev") || n.contains("NAND") || n.contains("SSD")
            || n.localizedCaseInsensitiveContains("battery") || n.localizedCaseInsensitiveContains("gas gauge")
    }

    /// Fanın alt/üst sınırı sabittir; bir kez okunur.
    private var fanRange: [Int: (min: Double?, max: Double?)] = [:]

    func read(_ detail: Detail = .summary) -> Snapshot {
        var snapshot = Snapshot()

        // Çip sıcaklığı: SMC varsa oradan (hızlı), yoksa HID'in tdie sensörlerinden.
        readSMCTemperatures(coreKeys, label: "CPU çekirdek", into: &snapshot)
        let indices: [Int]
        switch detail {
        case .headline: indices = coreKeys.isEmpty ? headlineIndices : []
        case .summary:
            readSMCTemperatures(gpuKeys, label: "GPU", into: &snapshot)
            indices = coreKeys.isEmpty ? summaryIndices : summaryIndices.filter { !headlineIndices.contains($0) }
        case .all:
            readSMCTemperatures(gpuKeys, label: "GPU", into: &snapshot)
            indices = Array(services.indices)
        }
        for index in indices {
            let service = services[index]
            guard let event = IOHIDServiceClientCopyEvent(service, kIOHIDEventTypeTemperature, 0, 0) else { continue }
            let value = IOHIDEventGetFloatValue(event, Int32(kIOHIDEventTypeTemperature << 16))
            Unmanaged<AnyObject>.fromOpaque(event).release()

            // 0 °C ve absürt değerler bağlı olmayan sensörlerden gelir, ele.
            guard value > 1, value < 150 else { continue }
            snapshot.temperatures.append(TemperatureReading(name: names[index], celsius: value))
        }

        for index in 0..<fanCount {
            guard let rpm = SMC.shared.readNumber("F\(index)Ac") else { continue }
            var range = fanRange[index] ?? (nil, nil)
            if range.min == nil { range.min = SMC.shared.readNumber("F\(index)Mn") }
            if range.max == nil { range.max = SMC.shared.readNumber("F\(index)Mx") }
            fanRange[index] = range
            snapshot.fans.append(FanReading(index: index,
                                            rpm: rpm,
                                            minRPM: range.min,
                                            maxRPM: range.max,
                                            targetRPM: SMC.shared.readNumber("F\(index)Tg")))
        }

        snapshot.systemPowerWatts = SMC.shared.readNumber("PSTR")

        return snapshot
    }
}
