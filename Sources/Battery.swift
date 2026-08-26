import Foundation
import IOKit.ps

struct BatteryState {
    /// Yüzde olarak şarj seviyesi (0–100).
    let percent: Int
    let isCharging: Bool
    /// Adaptöre takılı mı (şarj bitmiş "tam dolu" hali de dahil).
    let isPlugged: Bool
}

enum Battery {
    /// Dahili pilin anlık durumu. Pili olmayan Mac'lerde nil döner.
    static func read() -> BatteryState? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue()
                    as? [String: Any],
                  (info[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }

            let current = (info[kIOPSCurrentCapacityKey] as? Double) ?? 0
            let maximum = (info[kIOPSMaxCapacityKey] as? Double) ?? 100
            guard maximum > 0 else { continue }

            let ratio = min(1, max(0, current / maximum))
            return BatteryState(
                percent: Int((ratio * 100).rounded()),
                isCharging: (info[kIOPSIsChargingKey] as? Bool) ?? false,
                isPlugged: (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            )
        }
        return nil
    }
}
