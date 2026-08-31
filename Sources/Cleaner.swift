import AppKit

/// Temizlik: tarayıcı geçmişi/çerezleri, önbellek, günlükler, geçici dosyalar, Çöp.
/// Her kalem önce ölçülür, kullanıcı seçip "Temizle" der. Tarayıcı dosyaları tarayıcı açıkken
/// silinmez (önce kapatılır). Safari verisi Tam Disk Erişimi ister.
final class Cleaner: ObservableObject {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let detail: String
        let paths: [URL]
        var size: UInt64 = 0
        var count = 0
        var selected = false
        var needsFullDisk = false
        var browserBundle: String?
        var sqlite: (file: URL, statements: [String])?
        var isTrash = false
        /// Silmeden önce gösterilen uyarı (çerezler, eşitleme vb.).
        var warning: String?
        /// Safari: kendi menüsünden silmek daha doğru (iCloud kopyası da gider).
        var safariMenu = false
        /// Görünümde gruplama: "junk" (önemsiz, tek kalem), "browser", "leftover", "trash".
        var group = "junk"
    }

    static let cookieWarning = "Çerezleri silmek seni bütün sitelerden çıkarır; \"beni hatırla\" ve site ayarları gider, tekrar giriş yapman gerekir. Tarayıcıya kayıtlı şifreler ayrı dosyada durur, silinmez; ama iki aşamalı doğrulamada \"bu cihaza güven\" kayıtları gider."
    static let syncWarning = "Tarayıcı bir hesapla eşitleniyorsa geçmiş buluttan geri gelebilir; kalıcı silmek için tarayıcının kendi \"geçmişi sil\" komutunu kullan."

    @Published var entries: [Entry] = []
    @Published var isMeasuring = false
    @Published var log: [String] = []

    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let queue = DispatchQueue(label: "com.fullmod.cleaner", qos: .utility)

    private func lib(_ path: String) -> URL { home.appendingPathComponent("Library/" + path) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func chromiumProfiles(_ base: String) -> [URL] {
        let root = lib("Application Support/" + base)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.filter { $0 == "Default" || $0.hasPrefix("Profile ") }.map { root.appendingPathComponent($0) }
    }

    private func firefoxProfiles() -> [URL] {
        let root = lib("Application Support/Firefox/Profiles")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.map { root.appendingPathComponent($0) }
    }

    /// Kalemleri kurar ve boyutlarını arka planda ölçer.
    func measure() {
        var list: [Entry] = []

        // Safari
        if exists(lib("Safari")) {
            var sh = Entry(id: "safari.history", title: "Safari geçmişi", detail: "History.db (yerel kopya)",
                           paths: ["History.db", "History.db-wal", "History.db-shm", "History.db-lock"].map { lib("Safari/" + $0) },
                           needsFullDisk: true, browserBundle: "com.apple.Safari")
            sh.warning = "Safari geçmişi iCloud ile eşitlenir: yerel dosya silinse de geri gelir. Doğrusu yandaki \"Safari'de sil\" düğmesi (Safari → Geçmiş → Geçmişi Sil, iCloud kopyası dahil)."
            sh.safariMenu = true
            sh.group = "browser"
            list.append(sh)
            var sc = Entry(id: "safari.cookies", title: "Safari çerezleri", detail: "Cookies.binarycookies",
                           paths: [lib("Cookies/Cookies.binarycookies"),
                                   lib("Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies")],
                           needsFullDisk: true, browserBundle: "com.apple.Safari")
            sc.warning = Self.cookieWarning
            sc.group = "browser"
            list.append(sc)
        }
        // Chromium tabanlılar
        for (name, base, bundle) in [("Chrome", "Google/Chrome", "com.google.Chrome"),
                                     ("Brave", "BraveSoftware/Brave-Browser", "com.brave.Browser"),
                                     ("Edge", "Microsoft Edge", "com.microsoft.edgemac")] {
            let profiles = chromiumProfiles(base)
            guard !profiles.isEmpty else { continue }
            var h = Entry(id: "\(bundle).history", title: "\(name) geçmişi", detail: "History, Visited Links, Top Sites",
                          paths: profiles.flatMap { p in ["History", "History-journal", "Visited Links", "Top Sites"].map { p.appendingPathComponent($0) } },
                          browserBundle: bundle)
            h.warning = Self.syncWarning
            h.group = "browser"
            list.append(h)
            var c = Entry(id: "\(bundle).cookies", title: "\(name) çerezleri", detail: "Cookies (oturumlar kapanır, şifreler kalır)",
                          paths: profiles.flatMap { p in ["Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"].map { p.appendingPathComponent($0) } },
                          browserBundle: bundle)
            c.warning = Self.cookieWarning
            c.group = "browser"
            list.append(c)
            list.append(Entry(id: "\(bundle).cache", title: "\(name) önbelleği", detail: "Cache",
                              paths: [lib("Caches/" + base)] + profiles.map { $0.appendingPathComponent("Cache") },
                              browserBundle: bundle))
        }
        // Firefox: places.sqlite yer imlerini de tutar, dosya silinmez; yalnız geçmiş tabloları boşaltılır.
        let ff = firefoxProfiles()
        if !ff.isEmpty {
            for profile in ff {
                let places = profile.appendingPathComponent("places.sqlite")
                if exists(places) {
                    var e = Entry(id: "firefox.history." + profile.lastPathComponent, title: "Firefox geçmişi",
                                  detail: profile.lastPathComponent, paths: [places], browserBundle: "org.mozilla.firefox")
                    e.sqlite = (places, ["DELETE FROM moz_historyvisits;", "DELETE FROM moz_places WHERE id NOT IN (SELECT fk FROM moz_bookmarks WHERE fk IS NOT NULL);", "VACUUM;"])
                    e.warning = Self.syncWarning + " Yer imleri korunur."
                    e.group = "browser"
                    list.append(e)
                }
                let cookies = profile.appendingPathComponent("cookies.sqlite")
                if exists(cookies) {
                    var fc = Entry(id: "firefox.cookies." + profile.lastPathComponent, title: "Firefox çerezleri",
                                   detail: profile.lastPathComponent,
                                   paths: [cookies, profile.appendingPathComponent("cookies.sqlite-wal")],
                                   browserBundle: "org.mozilla.firefox")
                    fc.warning = Self.cookieWarning
                    fc.group = "browser"
                    list.append(fc)
                }
            }
        }
        // Sistem
        list.append(Entry(id: "caches", title: "Uygulama önbellekleri", detail: "~/Library/Caches (uygulamalar yeniden oluşturur)",
                          paths: [lib("Caches")]))
        list.append(Entry(id: "logs", title: "Günlük dosyaları", detail: "~/Library/Logs", paths: [lib("Logs")]))
        list.append(Entry(id: "reports", title: "Çökme raporları", detail: "~/Library/Logs/DiagnosticReports",
                          paths: [lib("Logs/DiagnosticReports")]))
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        list.append(Entry(id: "temp", title: "Geçici dosyalar", detail: "1 günden eski geçici dosyalar", paths: [temp]))
        var trash = Entry(id: "trash", title: "Çöp Kutusu", detail: "Finder ile boşaltılır", paths: [home.appendingPathComponent(".Trash")])
        trash.isTrash = true
        trash.group = "trash"
        list.append(trash)
        list.append(contentsOf: leftovers())

        entries = list
        isMeasuring = true
        queue.async { [weak self] in
            guard let self else { return }
            var sizes: [String: (UInt64, Int)] = [:]
            for entry in list {
                var total: UInt64 = 0, count = 0
                for path in entry.paths {
                    let (s, c) = self.measure(path, olderThanDays: entry.id == "temp" ? 1 : nil)
                    total += s; count += c
                }
                sizes[entry.id] = (total, count)
            }
            DispatchQueue.main.async {
                for index in self.entries.indices {
                    if let (s, c) = sizes[self.entries[index].id] { self.entries[index].size = s; self.entries[index].count = c }
                }
                self.isMeasuring = false
            }
        }
    }

    /// Silinmiş uygulamaların kalıntıları: ~/Library altında paket kimliğiyle (com.x.y) adlandırılmış
    /// klasör/dosyalar için o kimlikte kurulu uygulama var mı bakılır; yoksa kalıntı sayılır.
    private func leftovers() -> [Entry] {
        let places: [(String, String)] = [("Application Support", ""), ("Caches", ""), ("Containers", ""),
                                          ("HTTPStorages", ""), ("WebKit", ""), ("Logs", ""),
                                          ("Preferences", ".plist"), ("Saved Application State", ".savedState")]
        var byBundle: [String: [URL]] = [:]
        for (folder, suffix) in places {
            let dir = lib(folder)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in names {
                guard name.hasSuffix(suffix) else { continue }
                let id = suffix.isEmpty ? name : String(name.dropLast(suffix.count))
                let parts = id.split(separator: ".")
                guard parts.count >= 3, ["com", "org", "net", "io", "dev", "app", "de", "co", "me"].contains(String(parts[0])),
                      !id.hasPrefix("com.apple."), !id.contains("/") else { continue }
                byBundle[id, default: []].append(dir.appendingPathComponent(name))
            }
        }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var list: [Entry] = []
        for (id, paths) in byBundle.sorted(by: { $0.key < $1.key }) {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil, !running.contains(id) else { continue }
            // Kimlik, kurulu bir uygulamanın ön eki olabilir (com.google.Chrome.helper gibi): atla.
            if paths.count == 1, paths[0].lastPathComponent.hasSuffix(".plist"), id.count > 40 { continue }
            var e = Entry(id: "leftover." + id, title: "Kalıntı: \(id)", detail: paths.map { $0.lastPathComponent }.joined(separator: ", "), paths: paths)
            e.warning = "Bu kimlikte kurulu uygulama bulunamadı. Uygulamayı geri kurarsan ayarları sıfırdan başlar."
            e.group = "leftover"
            list.append(e)
        }
        return list
    }

    /// Safari'nin kendi menüsünden geçmişi siler (Geçmiş → Geçmişi Sil…); iCloud kopyası da gider.
    /// Erişilebilirlik izni ister (FullMod'da zaten var).
    func clearSafariHistoryViaMenu() {
        let script = """
        tell application "Safari" to activate
        delay 1
        tell application "System Events"
            tell process "Safari"
                try
                    click menu item "Geçmişi Sil…" of menu "Geçmiş" of menu bar 1
                on error
                    click menu item "Clear History…" of menu "History" of menu bar 1
                end try
            end tell
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        log.append(error == nil ? "Safari'de Geçmişi Sil penceresi açıldı; aralığı seçip onayla" : "Safari menüsü açılamadı (Erişilebilirlik / Otomasyon izni)")
    }

    private func measure(_ url: URL, olderThanDays: Int?) -> (UInt64, Int) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return (0, 0) }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .contentModificationDateKey]
        let cutoff = olderThanDays.map { Date().addingTimeInterval(-Double($0) * 86400) }
        func size(of file: URL) -> UInt64? {
            guard let v = try? file.resourceValues(forKeys: keys), v.isDirectory != true else { return nil }
            if let cutoff, let m = v.contentModificationDate, m > cutoff { return nil }
            return UInt64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        guard isDir.boolValue else { return (size(of: url) ?? 0, 1) }
        var total: UInt64 = 0, count = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) {
            for case let f as URL in e { if let s = size(of: f) { total += s; count += 1 } }
        }
        return (total, count)
    }

    /// Seçili kalemleri temizler. Tarayıcı açıksa önce kapatılır.
    func clean(completion: @escaping () -> Void) {
        let chosen = entries.filter(\.selected)
        // Önce tarayıcıları kapat.
        let bundles = Set(chosen.compactMap(\.browserBundle))
        for bundle in bundles {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
                app.terminate()
                log.append("\(app.localizedName ?? bundle) kapatıldı")
            }
        }
        let delay: TimeInterval = bundles.isEmpty ? 0 : 2
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            for entry in chosen { self.clean(entry) }
            self.measure()
            completion()
        }
    }

    private func clean(_ entry: Entry) {
        if entry.isTrash {
            let script = NSAppleScript(source: "tell application \"Finder\" to empty trash")
            var error: NSDictionary?
            script?.executeAndReturnError(&error)
            log.append(error == nil ? "Çöp boşaltıldı" : "Çöp boşaltılamadı (Finder izni gerekebilir)")
            return
        }
        if let sqlite = entry.sqlite {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = [sqlite.file.path, sqlite.statements.joined(separator: " ")]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
            log.append(process.terminationStatus == 0 ? "\(entry.title) temizlendi" : "\(entry.title) temizlenemedi")
            return
        }
        var removed: UInt64 = 0
        var failed = 0
        for path in entry.paths {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path.path, isDirectory: &isDir) else { continue }
            // Klasörlerin kendisi değil içeriği silinir (uygulamalar klasörü bekler).
            let targets: [URL]
            if isDir.boolValue, ["caches", "logs", "reports", "temp"].contains(entry.id) || entry.id.hasSuffix(".cache") {
                targets = (try? FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: nil)) ?? []
            } else {
                targets = [path]
            }
            let cutoff = entry.id == "temp" ? Date().addingTimeInterval(-86400) : nil
            for target in targets {
                if let cutoff, let m = try? target.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m > cutoff { continue }
                let (s, _) = measure(target, olderThanDays: nil)
                do { try FileManager.default.removeItem(at: target); removed += s } catch { failed += 1 }
            }
        }
        log.append("\(entry.title): \(removed.readableBytes) silindi" + (failed > 0 ? ", \(failed) öğe silinemedi (izin)" : ""))
    }
}
