import Foundation

/// Anlık ağ hızı. Çekirdeğin arayüz sayaçlarındaki farktan hesaplanır.
struct NetworkThroughput {
    let download: Double
    let upload: Double
}

final class NetworkReader {
    static let shared = NetworkReader()

    private var previous: (received: UInt64, sent: UInt64, at: Date)?

    /// İlk okumada nil döner (fark alınacak önceki değer yok).
    func read() -> NetworkThroughput? {
        var received: UInt64 = 0
        var sent: UInt64 = 0

        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, list != nil else { return nil }
        defer { freeifaddrs(list) }

        var entry = list
        while let current = entry {
            defer { entry = current.pointee.ifa_next }

            guard let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_LINK) else { continue }

            // Geri döngü ve sanal arayüzler gerçek trafik değil.
            let name = String(cString: current.pointee.ifa_name)
            let virtualPrefixes = ["lo", "utun", "gif", "stf", "awdl", "llw", "anpi", "bridge", "ap"]
            guard !virtualPrefixes.contains(where: { name.hasPrefix($0) }) else { continue }

            guard let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self)
            else { continue }
            received += UInt64(data.pointee.ifi_ibytes)
            sent += UInt64(data.pointee.ifi_obytes)
        }

        let now = Date()
        defer { previous = (received, sent, now) }

        guard let previous,
              received >= previous.received, sent >= previous.sent else { return nil }
        let elapsed = now.timeIntervalSince(previous.at)
        guard elapsed > 0.05 else { return nil }

        return NetworkThroughput(download: Double(received - previous.received) / elapsed,
                                 upload: Double(sent - previous.sent) / elapsed)
    }
}

extension Double {
    /// Saniyelik hız: "1.2 MB/s", "340 KB/s", "0".
    var readableSpeed: String {
        if self >= 1_048_576 { return String(format: "%.1f MB/s", self / 1_048_576) }
        if self >= 1024 { return String(format: "%.0f KB/s", self / 1024) }
        return "0"
    }

    /// Menü çubuğu için sıkı hâli: "1.2M", "340K", "0".
    var compactSpeed: String {
        if self >= 1_048_576 { return String(format: "%.1fM", self / 1_048_576) }
        if self >= 1024 { return String(format: "%.0fK", self / 1024) }
        return "0"
    }
}
