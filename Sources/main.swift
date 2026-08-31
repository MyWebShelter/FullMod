import AppKit

// build.sh kurulum sonrası bunu çağırır: girişte otomatik başlatmayı kurar ve çıkar.
if CommandLine.arguments.contains("--install-login-item") {
    exit(LoginItem.setEnabled(true) ? 0 : 1)
}

// Tek kopya koruması: launchd bir kopya başlatmışken elle açılırsa
// menü çubuğunda iki ikon oluşmasın.
if let bundleID = Bundle.main.bundleIdentifier {
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if let existing = others.first {
        // "FullMod --panel": çalışan kopyaya Kontrol Paneli'ni aç de.
        if CommandLine.arguments.contains("--panel") {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.fullmod.openPanel"),
                                                                        object: nil, userInfo: nil, deliverImmediately: true)
        } else {
            existing.activate()
        }
        exit(0)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// .accessory → Dock'ta ikon yok, sadece menü çubuğunda yaşar.
app.setActivationPolicy(.accessory)
app.run()
