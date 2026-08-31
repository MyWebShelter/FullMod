import AppKit
import Security

/// Etkinlik kaydı: hangi uygulama ne kadar CPU/bellek kullanmış, ne zaman açılıp kapanmış.
/// Her şey yerelde, ~/Library/Application Support/FullMod/kayit/GÜN.jsonl dosyalarında;
/// 30 günden eski dosyalar silinir, kullanıcı istediğinde hepsi silinir.
enum RecordLevel: String, CaseIterable {
    case simple = "basit"
    case general = "genel"
    case strict = "siki"

    var title: String {
        switch self {
        case .simple: return "Basit"
        case .general: return "Genel"
        case .strict: return "Sıkı"
        }
    }
    var detail: String {
        switch self {
        case .simple: return "10 dakikada bir yalnız sistem toplamı (CPU, bellek, ağ). Uygulama bazında kayıt yok."
        case .general: return "Dakikada bir: sistem toplamı + %2'den fazla CPU ya da 200 MB'tan fazla bellek kullanan uygulamalar; açılış/kapanış olayları."
        case .strict: return "10 saniyede bir: %0,5 üstü CPU ya da 50 MB üstü bellek kullanan her süreç (sistem süreçleri dahil); açılış/kapanış olayları."
        }
    }
    var interval: TimeInterval {
        switch self {
        case .simple: return 600
        case .general: return 60
        case .strict: return 10
        }
    }
}

/// Bir uygulamanın kod imzası sınıfı.
enum Signing: String, Codable {
    case apple = "Apple"
    case developer = "Developer ID / App Store"
    case adhoc = "yerel imza"
    case none = "imzasız"
    case system = "Apple (sistem)"
    case unknown = "?"

    static var cache: [String: Signing] = [:]

    static func of(path: String) -> Signing {
        if let c = cache[path] { return c }
        if path.hasPrefix("/System") || path.hasPrefix("/usr") || path.hasPrefix("/sbin") || path.hasPrefix("/bin") || path.hasPrefix("/Library/Apple") {
            cache[path] = .system; return .system
        }
        var result = Signing.unknown
        var code: SecStaticCode?
        // Paket içindeki ikiliyse paketin kendisine bak.
        var target = path
        if let range = path.range(of: ".app/") { target = String(path[..<range.lowerBound]) + ".app" }
        if SecStaticCodeCreateWithPath(URL(fileURLWithPath: target) as CFURL, [], &code) == errSecSuccess, let code {
            // Kaynak dosyaları doğrulanmaz (büyük paketlerde saniyeler sürer); imza ve ikili yeter.
            let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
            func satisfies(_ requirement: String) -> Bool {
                var req: SecRequirement?
                guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess, let req else { return false }
                return SecStaticCodeCheckValidityWithErrors(code, flags, req, nil) == errSecSuccess
            }
            if satisfies("anchor apple") { result = .apple }
            else if satisfies("anchor apple generic") { result = .developer }
            else if SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil) == errSecSuccess { result = .adhoc }
            else { result = .none }
        } else {
            result = .none
        }
        cache[path] = result
        return result
    }
}

struct AppUsage: Identifiable {
    var id: String { name }
    let name: String
    let path: String
    /// "2.1.251" ya da "bin" gibi anlamsız adlar yerine yoldaki anlamlı parça.
    var displayName: String {
        let generic = ["bin", "MacOS", "node", "python3", "python", "sh", "zsh", "bash", "Contents", "Resources", "versions", "lib"]
        let looksVersion = name.range(of: "^[0-9][0-9.]*$", options: .regularExpression) != nil
        guard looksVersion || generic.contains(name) else { return name }
        let parts = path.split(separator: "/").map(String.init)
        for part in parts.reversed() where !generic.contains(part) && part.range(of: "^[0-9][0-9.]*$", options: .regularExpression) == nil {
            let clean = part.hasPrefix(".") ? String(part.dropFirst()) : part
            if clean != name { return "\(clean) (\(name))" }
        }
        return name
    }
    var shortPath: String { (path as NSString).abbreviatingWithTildeInPath }
    var samples = 0
    var cpuSum = 0.0
    var cpuMax = 0.0
    var memMax: UInt64 = 0
    var memSum: UInt64 = 0
    var cpuSeconds = 0.0
    var signing: Signing = .unknown
    var flags: [String] = []
    var avgCPU: Double { samples > 0 ? cpuSum / Double(samples) : 0 }
    var avgMem: UInt64 { samples > 0 ? memSum / UInt64(samples) : 0 }
    var isFlagged: Bool { !flags.isEmpty }
}

struct AppEvent: Identifiable {
    let id = UUID()
    let time: Date
    let kind: String     // launch | quit
    let name: String
    let path: String
    let signing: Signing
    var suspicious: Bool
}

final class ActivityRecorder: ObservableObject {
    static let shared = ActivityRecorder()

    @Published var level: RecordLevel {
        didSet { UserDefaults.standard.set(level.rawValue, forKey: "recordLevel"); restart() }
    }
    @Published var usages: [AppUsage] = []
    @Published var events: [AppEvent] = []
    @Published var logSize: UInt64 = 0
    @Published var isLoading = false

    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.fullmod.activity", qos: .utility)
    private let reader = ProcessReader()
    private var lastNetwork: (down: UInt64, up: UInt64)?
    let directory: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FullMod/kayit")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    private let totalMemory: UInt64 = {
        var size: UInt64 = 0; var length = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &length, nil, 0); return size
    }()
    private let ownBundle = Bundle.main.bundleIdentifier ?? "com.fullmod.app"

    private init() {
        level = RecordLevel(rawValue: UserDefaults.standard.string(forKey: "recordLevel") ?? "") ?? .general
    }

    func start() {
        pruneOld()
        restart()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appQuit(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    private func restart() {
        timer?.invalidate()
        let t = Timer(timeInterval: level.interval, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = level.interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Süreç CPU'su iki okuma ister; ilk okuma referans.
        _ = reader.readAll()
    }

    // MARK: - Kayıt

    private func write(_ record: [String: Any]) {
        queue.async { [directory] in
            guard let data = try? JSONSerialization.data(withJSONObject: record) else { return }
            let file = directory.appendingPathComponent(Self.day.string(from: Date()) + ".jsonl")
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile(); handle.write(data); handle.write(Data("\n".utf8)); try? handle.close()
            } else {
                try? (data + Data("\n".utf8)).write(to: file)
            }
        }
    }

    private func sample() {
        var record: [String: Any] = ["t": Date().timeIntervalSince1970, "type": "sample", "iv": level.interval]
        if let cpu = SystemLoad.shared.cpu() { record["cpu"] = (cpu.busy * 1000).rounded() / 1000 }
        if let mem = SystemLoad.shared.memory() { record["mem"] = mem.used }
        if let net = NetworkReader.shared.read() { record["down"] = net.totalDownload; record["up"] = net.totalUpload }
        if level != .simple {
            let minCPU = level == .strict ? 0.5 : 2.0
            let minMem: UInt64 = level == .strict ? 50 * 1_048_576 : 200 * 1_048_576
            let processes = reader.readAll().filter { $0.cpu >= minCPU || $0.memory >= minMem }
            record["apps"] = processes.map { p -> [String: Any] in
                ["n": p.name, "p": p.path, "c": (p.cpu * 10).rounded() / 10, "m": p.memory]
            }
        }
        write(record)
    }

    @objc private func appLaunched(_ note: Notification) { event("launch", note) }
    @objc private func appQuit(_ note: Notification) { event("quit", note) }

    private func event(_ kind: String, _ note: Notification) {
        guard level != .simple,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier != ownBundle else { return }
        let path = app.bundleURL?.path ?? app.executableURL?.path ?? ""
        let signing = Signing.of(path: path)
        write(["t": Date().timeIntervalSince1970, "type": kind, "n": app.localizedName ?? "?", "b": app.bundleIdentifier ?? "",
               "p": path, "s": signing.rawValue])
        // Otomatik VirusTotal: Apple imzalı olmayan her açılan uygulama (özet sorgusu, dosya gitmez).
        if kind == "launch", VirusTotal.shared.autoScan, VirusTotal.shared.isConfigured, signing != .apple, signing != .system, !path.isEmpty {
            VirusTotal.shared.scan(path: path)
        }
    }

    private func pruneOld() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        for name in names where name.hasSuffix(".jsonl") {
            if let date = Self.day.date(from: String(name.dropLast(6))), date < cutoff {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    func deleteAll() {
        if let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
            for name in names { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        }
        usages = []; events = []; logSize = 0
    }

    // MARK: - Özetleme

    /// Son N günün kayıtlarını toplar; işaretleme kuralları burada.
    func load(days: Int) {
        isLoading = true
        let directory = self.directory, totalMemory = self.totalMemory
        let ownBundle = self.ownBundle
        let vtHashes = VirusTotal.shared.hashes, vtResults = VirusTotal.shared.results
        queue.async {
            var usages: [String: AppUsage] = [:]
            var events: [AppEvent] = []
            var size: UInt64 = 0
            let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
            for name in names where name.hasSuffix(".jsonl") {
                let file = directory.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: file) else { continue }
                size += UInt64(data.count)
                guard let date = Self.day.date(from: String(name.dropLast(6))), date.addingTimeInterval(86400) >= cutoff else { continue }
                for line in data.split(separator: 10) {
                    guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          let t = obj["t"] as? Double, t >= cutoff.timeIntervalSince1970,
                          let type = obj["type"] as? String else { continue }
                    if type == "sample" {
                        let interval = obj["iv"] as? Double ?? 60
                        for app in obj["apps"] as? [[String: Any]] ?? [] {
                            guard let n = app["n"] as? String else { continue }
                            let c = app["c"] as? Double ?? 0
                            let m = (app["m"] as? NSNumber)?.uint64Value ?? 0
                            var u = usages[n] ?? AppUsage(name: n, path: app["p"] as? String ?? "")
                            u.samples += 1; u.cpuSum += c; u.cpuMax = max(u.cpuMax, c)
                            u.memMax = max(u.memMax, m); u.memSum += m
                            u.cpuSeconds += c / 100 * interval
                            usages[n] = u
                        }
                    } else {
                        let path = obj["p"] as? String ?? ""
                        let signing = Signing(rawValue: obj["s"] as? String ?? "") ?? .unknown
                        events.append(AppEvent(time: Date(timeIntervalSince1970: t), kind: type, name: obj["n"] as? String ?? "?",
                                               path: path, signing: signing,
                                               suspicious: Self.unusualLocation(path) && (signing == .none || signing == .adhoc)))
                    }
                }
            }
            var list = Array(usages.values)
            for i in list.indices {
                let u = list[i]
                var flags: [String] = []
                if u.samples >= 3, u.avgCPU >= 40 { flags.append("aşırı CPU (ort. %\(Int(u.avgCPU)))") }
                else if u.cpuMax >= 150 { flags.append("CPU tepe %\(Int(u.cpuMax))") }
                if u.memMax >= totalMemory / 4 { flags.append("aşırı bellek (\(u.memMax.readableBytes))") }
                if !u.path.isEmpty {
                    let signing = Signing.of(path: u.path)
                    list[i].signing = signing
                    let weak = signing == .none || signing == .adhoc
                    let unusual = Self.unusualLocation(u.path)
                    if unusual && weak { flags.append("imzasız program alışılmadık yerden çalışıyor") }
                    else if signing == .none && u.avgCPU >= 10 { flags.append("imzasız ve yoğun") }
                }
                if u.path.contains(ownBundle) { flags = [] }
                if let h = vtHashes[VirusTotal.executable(for: u.path)], let vt = vtResults[h], vt.isBad { flags.append("VirusTotal: \(vt.summary)") }
                list[i].flags = flags
            }
            list.sort { ($0.isFlagged ? 1 : 0, $0.cpuSeconds) > ($1.isFlagged ? 1 : 0, $1.cpuSeconds) }
            let recent = Array(events.suffix(200).reversed())
            DispatchQueue.main.async {
                self.usages = list; self.events = recent; self.logSize = size; self.isLoading = false
            }
        }
    }

    /// Geçici klasörler, İndirilenler, gizli klasörler, paylaşılan kullanıcı klasörü.
    static func unusualLocation(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix("/tmp") || path.hasPrefix("/private/tmp") || path.hasPrefix("/private/var/folders") || path.hasPrefix("/Users/Shared") { return true }
        if path.hasPrefix(home + "/Downloads") || path.hasPrefix(home + "/Desktop") || path.hasPrefix(home + "/Documents") { return true }
        return path.split(separator: "/").contains { $0.hasPrefix(".") }
    }
}
