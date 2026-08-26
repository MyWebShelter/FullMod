import Foundation

/// CPU ve bellek kullanımı. İkisi de doğrudan Mach çağrısıyla okunur,
/// alt süreç başlatılmaz, ölçülen maliyet çağrı başına ~13 µs.

struct CPUUsage {
    /// 0–1 aralığında, tüm çekirdeklerin ortalaması.
    let user: Double
    let system: Double

    var busy: Double { user + system }
}

struct MemoryUsage {
    let used: UInt64
    let total: UInt64
    let compressed: UInt64
    let cached: UInt64

    var ratio: Double { total > 0 ? Double(used) / Double(total) : 0 }

    enum Pressure: Int {
        case normal = 1, warning = 2, critical = 4

        var title: String {
            switch self {
            case .normal: return "normal"
            case .warning: return "yüksek"
            case .critical: return "kritik"
            }
        }
    }
    let pressure: Pressure
}

final class SystemLoad {
    static let shared = SystemLoad()

    /// CPU yüzdesi iki okuma arasındaki farktan çıkar; ilk okumada nil döner.
    private var previousTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?

    private let pageSize: UInt64 = UInt64(vm_kernel_page_size)
    private let totalMemory: UInt64 = {
        var size: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &length, nil, 0)
        return size
    }()

    func cpu() -> CPUUsage? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount = mach_msg_type_number_t(0)

        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        var total = (user: UInt64(0), system: UInt64(0), idle: UInt64(0), nice: UInt64(0))
        for index in 0..<Int(cpuCount) {
            let base = index * Int(CPU_STATE_MAX)
            total.user += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            total.system += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            total.idle += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            total.nice += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }

        defer { previousTicks = total }
        guard let previous = previousTicks else { return nil }

        // Sayaçlar 32 bitte taştıysa bu turu atla.
        guard total.user >= previous.user, total.system >= previous.system,
              total.idle >= previous.idle, total.nice >= previous.nice else { return nil }

        let user = Double(total.user &- previous.user) + Double(total.nice &- previous.nice)
        let system = Double(total.system &- previous.system)
        let idle = Double(total.idle &- previous.idle)
        let sum = user + system + idle
        guard sum > 0 else { return nil }

        return CPUUsage(user: user / sum, system: system / sum)
    }

    func memory() -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride
                                           / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // Etkinlik Monitörü'nün "Kullanılan Bellek"i ile aynı hesap:
        // uygulama belleği (iç sayfalar − boşaltılabilirler) + sabitlenmiş + sıkıştırılmış.
        let app = UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count)
        let wired = UInt64(stats.wire_count)
        let compressed = UInt64(stats.compressor_page_count)

        return MemoryUsage(used: (app + wired + compressed) * pageSize,
                           total: totalMemory,
                           compressed: compressed * pageSize,
                           cached: UInt64(stats.external_page_count) * pageSize,
                           pressure: Self.pressure())
    }

    private static func pressure() -> MemoryUsage.Pressure {
        var level: Int32 = 0
        var length = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0
        else { return .normal }
        return MemoryUsage.Pressure(rawValue: Int(level)) ?? .normal
    }
}

extension UInt64 {
    /// Menü çubuğu için sıkı gösterim: "19G", "9.5G", "820M".
    var compactBytes: String {
        let gigabytes = Double(self) / 1_073_741_824
        if gigabytes >= 10 { return String(format: "%.0fG", gigabytes) }
        if gigabytes >= 1 { return String(format: "%.1fG", gigabytes) }
        return String(format: "%.0fM", Double(self) / 1_048_576)
    }

    /// 18,4 GB gibi kısa bir gösterim.
    var readableBytes: String {
        let gigabytes = Double(self) / 1_073_741_824
        if gigabytes >= 10 { return String(format: "%.0f GB", gigabytes) }
        if gigabytes >= 1 { return String(format: "%.1f GB", gigabytes) }
        return String(format: "%.0f MB", Double(self) / 1_048_576)
    }
}
