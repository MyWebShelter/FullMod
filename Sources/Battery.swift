import Foundation
import IOKit
import IOKit.ps

struct BatteryState {
    /// Yüzde olarak şarj seviyesi (0–100).
    let percent: Int
    let isCharging: Bool
    /// Adaptöre takılı mı (şarj bitmiş "tam dolu" hali de dahil).
    let isPlugged: Bool
    /// Dakika; bilinmiyorsa nil. Şarjdaysa dolmaya, değilse bitmeye kalan.
    let minutesRemaining: Int?

    // AppleSmartBattery ayrıntıları; okunamazsa nil.
    let cycleCount: Int?
    let designCapacity: Int?
    let maxCapacity: Int?
    let currentCapacity: Int?
    /// °C
    let temperature: Double?
    /// Volt
    let voltage: Double?
    /// Amper; pilden çekilirken negatif.
    let amperage: Double?
    let adapterWatts: Int?
    let adapterName: String?

    /// Sağlık: bugünkü tam kapasite / tasarım kapasitesi.
    var health: Double? {
        guard let designCapacity, let maxCapacity, designCapacity > 0 else { return nil }
        return Double(maxCapacity) / Double(designCapacity)
    }

    /// Pilin o an verdiği ya da aldığı güç (W).
    var powerWatts: Double? {
        guard let voltage, let amperage else { return nil }
        return voltage * amperage
    }
}

enum Battery {
    private static let service: io_service_t = IOServiceGetMatchingService(kIOMainPortDefault,
                                                                           IOServiceMatching("AppleSmartBattery"))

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
            let charging = (info[kIOPSIsChargingKey] as? Bool) ?? false
            let plugged = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

            var minutes: Int?
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            if let value = info[key] as? Int, value > 0 { minutes = value }

            let details = readDetails()
            func int(_ key: String) -> Int? { (details[key] as? NSNumber)?.intValue }

            let adapter = details["AdapterDetails"] as? [String: Any]
            let temperatureRaw = int("Temperature")
            let voltageRaw = int("Voltage")
            let amperageRaw = int("Amperage")

            return BatteryState(
                percent: Int((ratio * 100).rounded()),
                isCharging: charging,
                isPlugged: plugged,
                minutesRemaining: minutes,
                cycleCount: int("CycleCount"),
                designCapacity: int("DesignCapacity"),
                maxCapacity: int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity"),
                currentCapacity: int("AppleRawCurrentCapacity"),
                temperature: temperatureRaw.map { Double($0) / 100 },
                voltage: voltageRaw.map { Double($0) / 1000 },
                amperage: amperageRaw.map { Double($0) / 1000 },
                adapterWatts: (adapter?["Watts"] as? NSNumber)?.intValue,
                adapterName: adapter?["Name"] as? String ?? adapter?["Description"] as? String
            )
        }
        return nil
    }

    private static let detailKeys = ["CycleCount", "DesignCapacity", "AppleRawMaxCapacity", "NominalChargeCapacity",
                                     "AppleRawCurrentCapacity", "Temperature", "Voltage", "Amperage", "AdapterDetails"]

    /// Yalnizca gereken anahtarlar; butun sozlugu kopyalamak her turda gereksiz yuk.
    private static func readDetails() -> [String: Any] {
        guard service != 0 else { return [:] }
        var result: [String: Any] = [:]
        for key in detailKeys {
            if let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) {
                result[key] = value.takeRetainedValue()
            }
        }
        return result
    }
}
