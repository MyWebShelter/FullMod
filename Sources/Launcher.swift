import AppKit

/// Başlatıcı: "şu klasöre git, şu komutu çalıştır" kısayolları. Tek tıkla Terminal'de açılır.
/// Örnek: "Proje" → cd ~/Projeler/site && npm run dev
struct LaunchItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var directory: String     // "~" ile başlayabilir
    var command: String       // boş bırakılırsa sadece klasörde Terminal açılır
    var terminal = "Terminal" // "Terminal" ya da "iTerm"
}

final class Launcher: ObservableObject {
    @Published var items: [LaunchItem] { didSet { save() } }
    @Published var lastMessage: String?
    private let key = "launchItems"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([LaunchItem].self, from: data) {
            items = list
        } else {
            items = []   // kullanıcı kendi kısayollarını ekler
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Terminal'de yeni pencere: cd + komut. Kabuk için tek tırnak, AppleScript için çift tırnak kaçışlanır.
    func run(_ item: LaunchItem) {
        let dir = (item.directory as NSString).expandingTildeInPath
        let quotedDir = "'" + dir.replacingOccurrences(of: "'", with: "'\\''") + "'"
        var shell = "cd \(quotedDir)"
        let command = item.command.trimmingCharacters(in: .whitespacesAndNewlines)
        if !command.isEmpty { shell += " && " + command }
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        let script: String
        if item.terminal == "iTerm" {
            script = """
            tell application "iTerm"
                activate
                set w to (create window with default profile)
                tell current session of w to write text "\(escaped)"
            end tell
            """
        } else {
            script = """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
        }
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        lastMessage = error == nil ? "\(item.name) başlatıldı" : "Başlatılamadı: \(error?[NSAppleScript.errorMessage] ?? "")"
        fullModLog("baslatici: \(item.name) -> \(shell) \(error == nil ? "ok" : "hata")")
    }
}
