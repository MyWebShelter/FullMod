import AppKit

/// "FullMod hakkında" penceresi: sürüm, yapım tarihi ve ne yaptığı.
enum About {
    static let siteTitle = "mywebshelter.com"
    static let siteURL = URL(string: "https://mywebshelter.com")!

    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "FullMod",
            .applicationVersion: BuildInfo.version,
            .version: BuildInfo.buildNumber,
            .credits: credits,
        ])
    }

    private static var credits: NSAttributedString {
        let body = NSFont.systemFont(ofSize: 11)
        let bold = NSFont.boldSystemFont(ofSize: 11)
        let text = NSMutableAttributedString()

        func line(_ label: String, _ value: String) {
            text.append(NSAttributedString(string: label + "  ", attributes: [.font: bold]))
            text.append(NSAttributedString(string: value + "\n", attributes: [.font: body]))
        }

        text.append(NSAttributedString(
            string: "Menü çubuğundan sıcaklık, fan ve şarj takibi.\n\n",
            attributes: [.font: body]))

        // Yaratıcı, tıklanınca siteyi açar.
        text.append(NSAttributedString(string: "Yapan:  ", attributes: [.font: bold]))
        text.append(NSAttributedString(string: siteTitle + "\n", attributes: [
            .font: body,
            .link: siteURL,
        ]))

        line("Yapım tarihi:", BuildInfo.date)
        line("Yapıldığı makine:", BuildInfo.machine)
        line("macOS:", BuildInfo.system)

        text.append(NSAttributedString(
            string: "\nSıcaklıklar IOHIDEventSystem üzerinden okunur, fan ve güç " +
                    "değerleri SMC'den. Fan kademesini değiştirmek root gerektirdiği " +
                    "için yazma işini ayrı bir yardımcı süreç yapar; o kapanırsa fan " +
                    "30 saniye içinde sistem otomatiğine döner.\n",
            attributes: [.font: body]))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        text.addAttribute(.paragraphStyle, value: paragraph,
                          range: NSRange(location: 0, length: text.length))
        return text
    }
}
