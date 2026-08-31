import Foundation
import CryptoKit

/// VirusTotal sorgusu: dosyanın SHA-256 özeti gönderilir, dosyanın kendisi asla yüklenmez.
/// Yalnız kullanıcı kendi API anahtarını girdiyse çalışır; ücretsiz anahtar dakikada 4 sorgu.
final class VirusTotal: ObservableObject {
    static let shared = VirusTotal()

    struct Result: Codable {
        var malicious: Int
        var suspicious: Int
        var harmless: Int
        var undetected: Int
        var checked: Date
        var total: Int { malicious + suspicious + harmless + undetected }
        var known: Bool { total > 0 }
        var summary: String {
            if !known { return "VirusTotal'da yok" }
            if malicious == 0 && suspicious == 0 { return "temiz (\(total) motor)" }
            return "\(malicious + suspicious) / \(total) motor işaretledi"
        }
        var isBad: Bool { malicious > 0 || suspicious > 1 }
    }

    @Published var apiKey: String { didSet { UserDefaults.standard.set(apiKey, forKey: "vtApiKey") } }
    @Published var autoScan: Bool { didSet { UserDefaults.standard.set(autoScan, forKey: "vtAutoScan") } }
    @Published var results: [String: Result] = [:]     // sha256 → sonuç
    @Published var hashes: [String: String] = [:]      // yol → sha256
    @Published var pending = 0
    @Published var status: String?

    private let hashQueue = DispatchQueue(label: "com.fullmod.virustotal.hash", qos: .utility)
    /// Bir sonraki isteğin en erken zamanı (ücretsiz anahtar: dakikada 4 → 16 sn aralık).
    private var nextSlot = Date.distantPast
    private var queued = Set<String>()
    private let cacheFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FullMod/virustotal.json")

    var isConfigured: Bool { !apiKey.trimmingCharacters(in: .whitespaces).isEmpty }

    private init() {
        apiKey = UserDefaults.standard.string(forKey: "vtApiKey") ?? ""
        autoScan = UserDefaults.standard.bool(forKey: "vtAutoScan")
        if let data = try? Data(contentsOf: cacheFile),
           let saved = try? JSONDecoder().decode([String: [String: Result]].self, from: data) {
            results = saved["results"] ?? [:]
        }
        if let data = try? Data(contentsOf: cacheFile.deletingLastPathComponent().appendingPathComponent("virustotal-hashes.json")),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            hashes = saved
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(["results": results]) { try? data.write(to: cacheFile, options: .atomic) }
        if let data = try? JSONEncoder().encode(hashes) {
            try? data.write(to: cacheFile.deletingLastPathComponent().appendingPathComponent("virustotal-hashes.json"), options: .atomic)
        }
    }

    /// Uygulama paketiyse ana ikili; değilse dosyanın kendisi.
    static func executable(for path: String) -> String {
        if path.hasSuffix(".app"), let bundle = Bundle(path: path), let exe = bundle.executablePath { return exe }
        if let range = path.range(of: ".app/"), let bundle = Bundle(path: String(path[..<range.lowerBound]) + ".app"), let exe = bundle.executablePath { return exe }
        return path
    }

    func hash(of path: String, completion: @escaping (String?) -> Void) {
        let exe = Self.executable(for: path)
        if let h = hashes[exe] { completion(h); return }
        hashQueue.async {
            guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: exe)) else { DispatchQueue.main.async { completion(nil) }; return }
            var hasher = SHA256()
            while true {
                let chunk = handle.readData(ofLength: 4 * 1_048_576)
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
            }
            try? handle.close()
            let h = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            DispatchQueue.main.async { self.hashes[exe] = h; self.persist(); completion(h) }
        }
    }

    func result(for path: String) -> Result? {
        guard let h = hashes[Self.executable(for: path)] else { return nil }
        return results[h]
    }

    /// Yolu sorgular: önce özet, sonra (önbellekte yoksa) VirusTotal.
    func scan(path: String, force: Bool = false) {
        guard isConfigured else { status = "API anahtarı girilmemiş"; return }
        hash(of: path) { [weak self] h in
            guard let self, let h else { return }
            if !force, let r = self.results[h], Date().timeIntervalSince(r.checked) < 7 * 86400 { return }
            self.lookup(h)
        }
    }

    private func lookup(_ hash: String) {
        guard !queued.contains(hash) else { return }
        queued.insert(hash)
        pending += 1
        let slot = max(Date(), nextSlot)
        nextSlot = slot.addingTimeInterval(16)
        // Uyuyan iş parçacığı yerine ana kuyrukta zamanlanmış istek; yanıt geldiğinde işlenir.
        DispatchQueue.main.asyncAfter(deadline: .now() + slot.timeIntervalSinceNow) { [weak self] in self?.request(hash) }
    }

    private func request(_ hash: String) {
        var request = URLRequest(url: URL(string: "https://www.virustotal.com/api/v3/files/\(hash)")!)
        request.setValue(apiKey.trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "x-apikey")
        request.timeoutInterval = 20
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            var result = Result(malicious: 0, suspicious: 0, harmless: 0, undetected: 0, checked: Date())
            var message: String?
            if let error { message = "Ağ hatası: \(error.localizedDescription)" }
            else if code == 401 { message = "API anahtarı geçersiz" }
            else if code == 429 { message = "Sorgu sınırı aşıldı, sonra tekrar dene" }
            else if code == 200, let data,
                    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let attributes = (json["data"] as? [String: Any])?["attributes"] as? [String: Any],
                    let stats = attributes["last_analysis_stats"] as? [String: Any] {
                result.malicious = stats["malicious"] as? Int ?? 0
                result.suspicious = stats["suspicious"] as? Int ?? 0
                result.harmless = stats["harmless"] as? Int ?? 0
                result.undetected = stats["undetected"] as? Int ?? 0
            } else if code != 404 { message = "Beklenmeyen yanıt (\(code))" }   // 404: VirusTotal'da yok, boş sonuç kaydedilir
            DispatchQueue.main.async {
                guard let self else { return }
                self.queued.remove(hash)
                self.pending -= 1
                if let message { self.status = message } else {
                    self.results[hash] = result
                    self.status = "Son sorgu: \(result.summary)"
                    self.persist()
                }
            }
        }.resume()
    }
}
