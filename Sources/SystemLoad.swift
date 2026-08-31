import Foundation

/// CPU ve bellek kullanımı. İkisi de doğrudan Mach çağrısıyla okunur,
/// alt süreç başlatılmaz, ölçülen maliyet çağrı başına ~13 µs.

struct CPUUsage {
    /// 0–1 aralığında, tüm çekirdeklerin ortalaması.
    let user: Double
    let system: Double
    /// Çekirdek başına doluluk (0–1), çekirdek numarasına göre sıralı.
    let cores: [Double]
    /// 1 / 5 / 15 dakikalık yük ortalaması.
    let loadAverage: [Double]

    var busy: Double { user + system }
    var idle: Double { max(0, 1 - busy) }
}

/// Apple Silicon'da çekirdek kümeleri: verimlilik, performans (bazı çiplerde "süper").
struct CoreCluster {
    let name: String
    let count: Int
}

struct MemoryUsage {
    let used: UInt64
    let total: UInt64
    let app: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64
    let free: UInt64
    let swapUsed: UInt64
    let swapTotal: UInt64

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
    private var previousTicks: [[UInt64]]?

    private let pageSize: UInt64 = UInt64(vm_kernel_page_size)
    private let totalMemory: UInt64 = {
        var size: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &length, nil, 0)
        return size
    }()

    /// Çekirdek kümeleri, düşük numaralı çekirdekten yükseğe doğru
    /// (Apple Silicon'da verimlilik çekirdekleri önce gelir).
    let clusters: [CoreCluster] = {
        var found: [CoreCluster] = []
        for level in 0..<4 {
            var count: Int32 = 0
            var length = MemoryLayout<Int32>.size
            guard sysctlbyname("hw.perflevel\(level).logicalcpu", &count, &length, nil, 0) == 0,
                  count > 0 else { break }
            var nameLength = 0
            sysctlbyname("hw.perflevel\(level).name", nil, &nameLength, nil, 0)
            var buffer = [CChar](repeating: 0, count: max(nameLength, 1))
            sysctlbyname("hw.perflevel\(level).name", &buffer, &nameLength, nil, 0)
            let raw = String(cString: buffer)
            let name: String
            switch raw.lowercased() {
            case "efficiency": name = "Verimlilik"
            case "performance": name = "Performans"
            case "super": name = "Süper"
            default: name = raw.isEmpty ? "Küme \(level + 1)" : raw
            }
            found.append(CoreCluster(name: name, count: Int(count)))
        }
        // perflevel0 en güçlü küme; çekirdek numaraları ise en zayıftan başlar.
        return found.reversed()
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

        // Her çekirdek için [user, system, idle, nice].
        var ticks: [[UInt64]] = []
        for index in 0..<Int(cpuCount) {
            let base = index * Int(CPU_STATE_MAX)
            ticks.append([
                UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])),
                UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])),
                UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])),
                UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])),
            ])
        }

        defer { previousTicks = ticks }
        guard let previous = previousTicks, previous.count == ticks.count else { return nil }

        var totalUser = 0.0, totalSystem = 0.0, totalIdle = 0.0
        var cores: [Double] = []
        for (now, before) in zip(ticks, previous) {
            // Sayaçlar 32 bitte taştıysa bu turu atla.
            guard now[0] >= before[0], now[1] >= before[1], now[2] >= before[2], now[3] >= before[3]
            else { return nil }
            let user = Double(now[0] - before[0]) + Double(now[3] - before[3])
            let system = Double(now[1] - before[1])
            let idle = Double(now[2] - before[2])
            let sum = user + system + idle
            cores.append(sum > 0 ? (user + system) / sum : 0)
            totalUser += user
            totalSystem += system
            totalIdle += idle
        }
        let sum = totalUser + totalSystem + totalIdle
        guard sum > 0 else { return nil }

        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)

        return CPUUsage(user: totalUser / sum, system: totalSystem / sum, cores: cores, loadAverage: load)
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

        var swap = xsw_usage()
        var swapLength = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapLength, nil, 0)

        return MemoryUsage(used: (app + wired + compressed) * pageSize,
                           total: totalMemory,
                           app: app * pageSize,
                           wired: wired * pageSize,
                           compressed: compressed * pageSize,
                           cached: UInt64(stats.external_page_count) * pageSize,
                           free: UInt64(stats.free_count) * pageSize,
                           swapUsed: swap.xsu_used,
                           swapTotal: swap.xsu_total,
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
    /// 18,4 GB gibi kısa bir gösterim.
    var readableBytes: String {
        let gigabytes = Double(self) / 1_073_741_824
        if gigabytes >= 100 { return String(format: "%.0f GB", gigabytes) }
        if gigabytes >= 1 { return String(format: "%.1f GB", gigabytes) }
        if self >= 1_048_576 { return String(format: "%.0f MB", Double(self) / 1_048_576) }
        return String(format: "%.0f KB", Double(self) / 1024)
    }
}
