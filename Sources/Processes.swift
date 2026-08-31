import AppKit
import Foundation

/// Popover'daki "en çok kullananlar" listesi için süreç örnekleri.
/// libproc ile okunur; alt süreç (top/ps) başlatılmaz.
struct ProcessSample: Identifiable {
    var id: pid_t { pid }
    let pid: pid_t
    var name: String
    var icon: NSImage?
    /// Yüzde; çok çekirdekte 100'ü aşabilir (Etkinlik Monitörü ile aynı).
    let cpu: Double
    /// Fiziksel ayak izi, bayt.
    let memory: UInt64
    var path: String = ""
}

final class ProcessReader {
    static let shared = ProcessReader()

    private var pathCache: [pid_t: String] = [:]

    /// Kayıt için: tüm süreçler, ad ve yol ile (simge yok). CPU deltaları bu okuyucunun kendi
    /// önceki örneğine göre.
    func readAll() -> [ProcessSample] {
        let samples = collect()
        var out: [ProcessSample] = []
        var live = Set<pid_t>()
        for var s in samples {
            live.insert(s.pid)
            if pathCache[s.pid] == nil {
                var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
                pathCache[s.pid] = proc_pidpath(s.pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
            }
            s.path = pathCache[s.pid] ?? ""
            if let app = NSRunningApplication(processIdentifier: s.pid), let name = app.localizedName { s.name = name }
            else if !s.path.isEmpty { s.name = (s.path as NSString).lastPathComponent }
            else {
                var short = [CChar](repeating: 0, count: 64)
                proc_name(s.pid, &short, UInt32(short.count))
                s.name = String(cString: short)
            }
            out.append(s)
        }
        pathCache = pathCache.filter { live.contains($0.key) }
        return out
    }

    private var previous: [pid_t: UInt64] = [:]
    private var previousAt: Date?
    private var iconCache: [pid_t: (name: String, icon: NSImage?)] = [:]

    /// Mach zaman birimini nanosaniyeye çevirmek için.
    private let timebase: (numer: Double, denom: Double) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (Double(info.numer), Double(info.denom))
    }()

    /// Deltalar iki okuma ister; ilk okumada CPU değerleri 0 gelir.
    func read(top: Int = 8) -> [ProcessSample] {
        let samples = collect()
        // Yalnizca gosterilecek adaylarin adi ve simgesi cozulur; digerleri bos kalir.
        var wanted = Set<pid_t>()
        for s in samples.sorted(by: { $0.cpu > $1.cpu }).prefix(top) where s.cpu > 0 { wanted.insert(s.pid) }
        for s in samples.sorted(by: { $0.memory > $1.memory }).prefix(top) { wanted.insert(s.pid) }
        iconCache = iconCache.filter { wanted.contains($0.key) }
        return samples.filter { wanted.contains($0.pid) }.map { s in
            var s = s
            let identity = identity(for: s.pid)
            s.name = identity.name; s.icon = identity.icon
            return s
        }
    }

    /// Ham örnek: pid, CPU yüzdesi (bir önceki okumaya göre) ve bellek.
    private func collect() -> [ProcessSample] {
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.stride + 16)
        let filled = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids,
                                   Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard filled > 0 else { return [] }
        pids = Array(pids.prefix(Int(filled) / MemoryLayout<pid_t>.stride))

        let now = Date()
        let elapsed = previousAt.map { now.timeIntervalSince($0) } ?? 0
        var current: [pid_t: UInt64] = [:]
        var samples: [ProcessSample] = []

        for pid in pids where pid > 0 {
            var info = rusage_info_current()
            let ok = withUnsafeMutablePointer(to: &info) { pointer -> Int32 in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
                }
            }
            guard ok == 0 else { continue }

            let ticks = info.ri_user_time + info.ri_system_time
            current[pid] = ticks

            var cpu = 0.0
            if elapsed > 0, let before = previous[pid], ticks >= before {
                let nanoseconds = Double(ticks - before) * timebase.numer / timebase.denom
                cpu = nanoseconds / (elapsed * 1_000_000_000) * 100
            }

            samples.append(ProcessSample(pid: pid, name: "", icon: nil, cpu: cpu, memory: info.ri_phys_footprint))
        }

        previous = current
        previousAt = now
        return samples
    }

    /// Ad ve simge pid değişmedikçe aynı kalır; her turda dosya sisteminden okumayalım.
    private func identity(for pid: pid_t) -> (name: String, icon: NSImage?) {
        if let cached = iconCache[pid] { return cached }

        var result: (name: String, icon: NSImage?)
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName {
            result = (name, app.icon)
        } else {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            var name = ""
            var icon: NSImage?
            if length > 0 {
                let path = String(cString: buffer)
                name = (path as NSString).lastPathComponent
                // Uygulama paketinin içindeki yardımcılar paketin simgesini alsın.
                if let range = path.range(of: ".app/") {
                    icon = NSWorkspace.shared.icon(forFile: String(path[..<range.lowerBound]) + ".app")
                }
            }
            if name.isEmpty {
                var short = [CChar](repeating: 0, count: 64)
                proc_name(pid, &short, UInt32(short.count))
                name = String(cString: short)
            }
            if icon == nil {
                icon = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
            }
            result = (name.isEmpty ? "pid \(pid)" : name, icon)
        }
        iconCache[pid] = result
        return result
    }
}
