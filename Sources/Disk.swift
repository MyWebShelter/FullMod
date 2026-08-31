import Foundation
import IOKit

/// Başlangıç diskinin doluluğu ve anlık okuma/yazma hızı.
struct DiskUsage {
    let name: String
    let total: UInt64
    let free: UInt64

    var used: UInt64 { total > free ? total - free : 0 }
    var ratio: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct DiskActivity {
    /// Bayt/saniye.
    let read: Double
    let write: Double
}

final class DiskReader {
    static let shared = DiskReader()

    private var previous: (read: UInt64, write: UInt64, at: Date)?
    private var cachedUsage: (value: DiskUsage?, at: Date)?

    /// Finder'ın gösterdiği rakamlarla aynı: "önemli kullanım için boş alan".
    /// Sorgu ~8 ms sürüyor ve değer yavaş değişiyor: 30 saniyede bir yenilenir.
    func usage() -> DiskUsage? {
        if let cachedUsage, Date().timeIntervalSince(cachedUsage.at) < 30 { return cachedUsage.value }
        let value = readUsage()
        cachedUsage = (value, Date())
        return value
    }

    private func readUsage() -> DiskUsage? {
        let root = URL(fileURLWithPath: "/")
        guard let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                              .volumeAvailableCapacityForImportantUsageKey,
                                                              .volumeNameKey]),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DiskUsage(name: values.volumeName ?? "Macintosh HD",
                         total: UInt64(max(total, 0)),
                         free: UInt64(max(free, 0)))
    }

    /// Tüm blok sürücülerin toplam sayaçlarındaki farktan hesaplanır. İlk okumada nil.
    func activity() -> DiskActivity? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var write: UInt64 = 0
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let value = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString,
                                                              kCFAllocatorDefault, 0),
                  let stats = value.takeRetainedValue() as? [String: Any] else { continue }
            read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            write += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }

        let now = Date()
        defer { previous = (read, write, now) }
        guard let previous, read >= previous.read, write >= previous.write else { return nil }
        let elapsed = now.timeIntervalSince(previous.at)
        guard elapsed > 0.05 else { return nil }
        return DiskActivity(read: Double(read - previous.read) / elapsed,
                            write: Double(write - previous.write) / elapsed)
    }
}
