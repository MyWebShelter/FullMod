import Foundation
import IOKit

/// GPU kullanımı. IOAccelerator'ın PerformanceStatistics sözlüğünden okunur;
/// alt süreç ya da ayrıcalık gerekmez.
struct GPUUsage {
    /// 0–1 aralığında.
    let device: Double
    let renderer: Double
    let tiler: Double
    /// GPU'nun o an tuttuğu sistem belleği.
    let memoryInUse: UInt64
}

final class GPUReader {
    static let shared = GPUReader()

    private let service: io_service_t

    private init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    }

    deinit {
        if service != 0 { IOObjectRelease(service) }
    }

    func read() -> GPUUsage? {
        guard service != 0 else { return nil }

        // Tüm özellik sözlüğünü kurmak yerine tek anahtarı çekiyoruz:
        // ölçümde 910 µs → 30 µs farkı yapıyor.
        guard let value = IORegistryEntryCreateCFProperty(service,
                                                          "PerformanceStatistics" as CFString,
                                                          kCFAllocatorDefault, 0),
              let stats = value.takeRetainedValue() as? [String: Any]
        else { return nil }

        func ratio(_ key: String) -> Double {
            ((stats[key] as? NSNumber)?.doubleValue ?? 0) / 100
        }

        return GPUUsage(device: ratio("Device Utilization %"),
                        renderer: ratio("Renderer Utilization %"),
                        tiler: ratio("Tiler Utilization %"),
                        memoryInUse: (stats["In use system memory"] as? NSNumber)?.uint64Value ?? 0)
    }
}
