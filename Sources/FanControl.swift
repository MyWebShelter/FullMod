import Foundation

/// Fanın çalışma kademesi.
enum FanMode: String, CaseIterable {
    /// Firmware ne yapıyorsa o; FullMod hiçbir şeye karışmaz.
    case auto
    /// Fanın min–max aralığının ortası.
    case medium
    /// Fanın azami devri.
    case full

    var title: String {
        switch self {
        case .auto: return "Otomatik (sistem varsayılanı)"
        case .medium: return "Orta"
        case .full: return "Tam güç"
        }
    }

    /// Fanın kendi min–max aralığında yüzde karşılığı; otomatikte hedef yok.
    /// Yüzde gönderiyoruz çünkü çok fanlı makinelerde her fanın aralığı farklı.
    var level: Double? {
        switch self {
        case .auto: return nil
        case .medium: return 50
        case .full: return 100
        }
    }

    /// Menüde göstermek için: verilen aralıkta bu kademenin karşılığı.
    func targetRPM(min: Double, max: Double) -> Double? {
        guard let level else { return nil }
        return min + (max - min) * (level / 100)
    }
}

/// Root yardımcı daemon'a Unix soketi üzerinden komut yollar.
/// Daemon kurulu değilse her çağrı sessizce başarısız olur (uygulama okumaya devam eder).
enum FanControl {
    static let socketPath = "/var/run/fullmod.sock"

    static var isHelperInstalled: Bool {
        FileManager.default.fileExists(atPath: socketPath)
    }

    private static let queue = DispatchQueue(label: "com.fullmod.fancontrol")

    /// Kademeyi uygular. Yanıt ana kuyrukta döner; nil = daemon'a ulaşılamadı.
    /// Hedefi yüzde olarak yolluyoruz; her fanın kendi aralığına çevirmek daemon'un işi.
    static func apply(_ mode: FanMode, reply: ((String?) -> Void)? = nil) {
        let command = mode.level.map { "level \(Int($0))" } ?? "auto"
        send(command, reply: reply)
    }

    static func send(_ command: String, reply: ((String?) -> Void)? = nil) {
        queue.async {
            let response = exchange(command)
            if let reply {
                DispatchQueue.main.async { reply(response) }
            }
        }
    }

    /// Bağlan, tek satır yolla, tek satır oku, kapat. Bloklamaması için kısa zaman aşımı.
    private static func exchange(_ command: String) -> String? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathSize = MemoryLayout.size(ofValue: addr.sun_path)
        socketPath.withCString { source in
            withUnsafeMutablePointer(to: &addr.sun_path) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: pathSize) { destination in
                    _ = strlcpy(destination, source, pathSize)
                }
            }
        }

        let connected = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                connect(fd, generic, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        var line = command + "\n"
        let sent = line.withUTF8 { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        guard sent > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: 256)
        let count = recv(fd, &buffer, buffer.count, 0)
        guard count > 0 else { return nil }
        return String(decoding: buffer[0..<count], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
