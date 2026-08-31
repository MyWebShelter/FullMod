import Foundation
import SystemConfiguration

/// Anlık ağ hızı. Çekirdeğin arayüz sayaçlarındaki farktan hesaplanır.
struct NetworkThroughput {
    let download: Double
    let upload: Double
    /// Uygulama açıldığından beri geçen toplam trafik.
    let totalDownload: UInt64
    let totalUpload: UInt64
    /// Etkin arayüz: BSD adı ("en0"), kullanıcıya gösterilen adı ("Wi-Fi") ve yerel IP.
    let interface: String?
    let interfaceName: String?
    let localIP: String?
}

final class NetworkReader {
    static let shared = NetworkReader()

    private var previous: (received: UInt64, sent: UInt64, at: Date)?
    private var baseline: (received: UInt64, sent: UInt64)?
    private var displayNames: [String: String] = [:]
    private var displayNamesAt: Date?

    private static let virtualPrefixes = ["lo", "utun", "gif", "stf", "awdl", "llw", "anpi", "bridge", "ap", "vmenet"]

    /// İlk okumada nil döner (fark alınacak önceki değer yok).
    func read() -> NetworkThroughput? {
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var active: (name: String, bytes: UInt64)?
        var addresses: [String: String] = [:]

        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, list != nil else { return nil }
        defer { freeifaddrs(list) }

        var entry = list
        while let current = entry {
            defer { entry = current.pointee.ifa_next }
            guard let address = current.pointee.ifa_addr else { continue }
            let name = String(cString: current.pointee.ifa_name)
            // Geri döngü ve sanal arayüzler gerçek trafik değil.
            guard !Self.virtualPrefixes.contains(where: { name.hasPrefix($0) }) else { continue }

            switch Int32(address.pointee.sa_family) {
            case AF_LINK:
                guard let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self)
                else { continue }
                let bytes = UInt64(data.pointee.ifi_ibytes) + UInt64(data.pointee.ifi_obytes)
                received += UInt64(data.pointee.ifi_ibytes)
                sent += UInt64(data.pointee.ifi_obytes)
                let flags = Int32(current.pointee.ifa_flags)
                if flags & IFF_UP != 0, flags & IFF_RUNNING != 0, bytes > (active?.bytes ?? 0) {
                    active = (name, bytes)
                }
            case AF_INET:
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    addresses[name] = String(cString: host)
                }
            default:
                continue
            }
        }

        let now = Date()
        // Sayaçlar geriye gidebilir (arayüz kalkınca, 32 bit sayaç sarınca): taşma olmasın
        // diye başlangıç noktası sıfırlanır, hız da bu turda hesaplanmaz.
        if let base = baseline, received >= base.received, sent >= base.sent {
        } else {
            baseline = (received, sent)
        }
        defer { previous = (received, sent, now) }

        guard let previous,
              received >= previous.received, sent >= previous.sent else { return nil }
        let elapsed = now.timeIntervalSince(previous.at)
        guard elapsed > 0.05 else { return nil }

        // IP'si olan en yoğun arayüz "etkin" sayılır.
        let interface = active?.name
        return NetworkThroughput(download: Double(received - previous.received) / elapsed,
                                 upload: Double(sent - previous.sent) / elapsed,
                                 totalDownload: received - (baseline?.received ?? received),
                                 totalUpload: sent - (baseline?.sent ?? sent),
                                 interface: interface,
                                 interfaceName: interface.flatMap { displayName(for: $0) },
                                 localIP: interface.flatMap { addresses[$0] })
    }

    /// "en0" → "Wi-Fi". Liste dakikada bir yenilenir; çağrı ucuz değil.
    private func displayName(for bsdName: String) -> String? {
        if let at = displayNamesAt, Date().timeIntervalSince(at) < 60, !displayNames.isEmpty {
            return displayNames[bsdName]
        }
        displayNamesAt = Date()
        displayNames = [:]
        for interface in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
            else { continue }
            displayNames[bsd] = display
        }
        return displayNames[bsdName]
    }
}

extension Double {
    /// Saniyelik hız: "1.2 MB/s", "340 KB/s", "0 KB/s".
    var readableSpeed: String {
        if self >= 1_073_741_824 { return String(format: "%.1f GB/s", self / 1_073_741_824) }
        if self >= 1_048_576 { return String(format: "%.1f MB/s", self / 1_048_576) }
        if self >= 1024 { return String(format: "%.0f KB/s", self / 1024) }
        return "0 KB/s"
    }

    /// Menü çubuğu için sıkı hâli: "1.2M", "340K", "0".
    var compactSpeed: String {
        if self >= 1_048_576 { return String(format: "%.1fM", self / 1_048_576) }
        if self >= 1024 { return String(format: "%.0fK", self / 1024) }
        return "0"
    }
}
