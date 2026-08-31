import AppKit

extension AppDelegate {
    // MARK: - Ayar menüsü (sağ tık ya da popover'daki dişli)

    func rebuildMenu() {
        let menu = settingsMenu
        menu.removeAllItems()

        // Kısa özet: her modülün o anki değeri. Değer sütunu menünün geri kalanı kadar
        // geniş tutulur ki sağda boşluk kalmasın; menü açıkken yalnız değerler güncellenir.
        let summary = summaryRows()
        measureColumn(for: summary.map { ($0.0, $0.1) }, atLeast: 236)
        let panelItem = NSMenuItem(title: "Kontrol Paneli…", action: #selector(openControlPanel), keyEquivalent: "")
        panelItem.target = self
        panelItem.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: nil)
        menu.addItem(panelItem)
        menu.addItem(.separator())
        menu.addItem(header("FullMod"))
        summaryItems = []
        for (label, value, tint) in summary {
            let item = row(label, value, tint: tint)
            summaryItems.append((item, label))
            menu.addItem(item)
        }

        menu.addItem(.separator())
        addFanModeSection(to: menu)
        menu.addItem(.separator())

        // Tüm sensörler
        let allItem = NSMenuItem(title: "Tüm sensörler (\(snapshot.temperatures.count))", action: nil, keyEquivalent: "")
        let allMenu = NSMenu()
        for reading in snapshot.temperatures.sorted(by: { $0.celsius > $1.celsius }) {
            allMenu.addItem(row(reading.name, String(format: "%.1f °C", reading.celsius)))
        }
        if allMenu.numberOfItems == 0 { allMenu.addItem(row("Sensör bulunamadı", "")) }
        allItem.submenu = allMenu
        menu.addItem(allItem)

        // Güncelleme sıklığı
        let intervalItem = NSMenuItem(title: "Güncelleme sıklığı", action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu()
        for seconds in [1.0, 2.0, 5.0, 10.0] {
            let item = NSMenuItem(title: "\(Int(seconds)) saniye", action: #selector(setInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = abs(interval - seconds) < 0.01 ? .on : .off
            intervalMenu.addItem(item)
        }
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        // Menü çubuğu modülleri
        let styleItem = NSMenuItem(title: "Menü çubuğunda", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        let enabled = enabledModules
        for module in Module.allCases {
            let item = NSMenuItem(title: module.title, action: #selector(toggleModule(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = module.rawValue
            item.state = enabled.contains(module) ? .on : .off
            styleMenu.addItem(item)
        }
        styleMenu.addItem(.separator())
        let colorItem = NSMenuItem(title: "Değerleri renklendir (yeşil → sarı → turuncu → kırmızı)", action: #selector(toggleColorful), keyEquivalent: "")
        colorItem.target = self
        colorItem.state = colorful ? .on : .off
        styleMenu.addItem(colorItem)
        styleMenu.addItem(subtitle("Öğeleri ⌘ basılı tutup sürükleyerek sıralayabilirsin"))
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        // Başlatıcı
        if !launcher.items.isEmpty {
            let launchItem = NSMenuItem(title: "Başlat", action: nil, keyEquivalent: "")
            let launchMenu = NSMenu()
            for item in launcher.items {
                let m = NSMenuItem(title: item.name, action: #selector(runLaunchItem(_:)), keyEquivalent: "")
                m.target = self
                m.representedObject = item.id.uuidString
                launchMenu.addItem(m)
            }
            launchItem.submenu = launchMenu
            menu.addItem(launchItem)
        }

        // Pano
        let panoItem = NSMenuItem(title: "Pano", action: nil, keyEquivalent: "")
        let panoMenu = NSMenu()
        let openPano = NSMenuItem(title: "Geçmişi aç   ⌘⌥V", action: #selector(openClipboard), keyEquivalent: "")
        openPano.target = self
        panoMenu.addItem(openPano)
        panoMenu.addItem(.separator())
        let recent = clipboard.store.items.prefix(10)
        if recent.isEmpty {
            panoMenu.addItem(subtitle("Henüz bir şey kopyalanmadı"))
        }
        for it in recent {
            let title = it.kind == "image" ? "🖼 " + (it.text.isEmpty ? "Resim" : oneLine(it.text, 50)) : oneLine(it.text, 60)
            let m = NSMenuItem(title: title, action: #selector(pasteClipboardItem(_:)), keyEquivalent: "")
            m.target = self
            m.representedObject = it.hash
            panoMenu.addItem(m)
        }
        panoMenu.addItem(.separator())
        let limitItem = NSMenuItem(title: "Kayıt sınırı: \(clipboard.store.config.maxItems)", action: nil, keyEquivalent: "")
        let limitMenu = NSMenu()
        for n in [50, 100, 200, 500, 1000] {
            let m = NSMenuItem(title: "\(n) kayıt", action: #selector(setClipboardLimit(_:)), keyEquivalent: "")
            m.target = self
            m.representedObject = n
            m.state = n == clipboard.store.config.maxItems ? .on : .off
            limitMenu.addItem(m)
        }
        limitItem.submenu = limitMenu
        panoMenu.addItem(limitItem)
        let clearPano = NSMenuItem(title: "Geçmişi temizle…", action: #selector(clearClipboard), keyEquivalent: "")
        clearPano.target = self
        panoMenu.addItem(clearPano)
        let confPano = NSMenuItem(title: "Ayar dosyasını aç (hariç tutulan uygulamalar)", action: #selector(openClipboardConfig), keyEquivalent: "")
        confPano.target = self
        panoMenu.addItem(confPano)
        panoItem.submenu = panoMenu
        menu.addItem(panoItem)

        // Fare düzeltmeleri
        let mouseItem = NSMenuItem(title: "Fare", action: nil, keyEquivalent: "")
        let mouseMenu = NSMenu()
        let scrollItem = NSMenuItem(title: "Fare tekerleği ters (trackpad değişmez)", action: #selector(toggleReverseScroll), keyEquivalent: "")
        scrollItem.target = self
        scrollItem.state = mouse.reverseScroll ? .on : .off
        mouseMenu.addItem(scrollItem)
        let quitItem = NSMenuItem(title: "Kırmızı çarpı son pencereyse uygulamadan çıkar", action: #selector(toggleCloseQuits), keyEquivalent: "")
        quitItem.target = self
        quitItem.state = mouse.closeQuits ? .on : .off
        mouseMenu.addItem(quitItem)
        mouseMenu.addItem(.separator())
        if MouseTweaks.isTrusted {
            mouseMenu.addItem(subtitle(mouse.isActive ? "Erişilebilirlik izni var, etkin" : "İzin var, kuruluyor…"))
        } else {
            mouseMenu.addItem(subtitle("İkisi de Erişilebilirlik izni ister"))
            let ask = NSMenuItem(title: "Erişilebilirlik izni ver…", action: #selector(askAccessibility), keyEquivalent: "")
            ask.target = self
            mouseMenu.addItem(ask)
        }
        mouseItem.submenu = mouseMenu
        menu.addItem(mouseItem)

        // Şarj çerçevesi
        let glowItem = NSMenuItem(title: "Şarj çerçevesi", action: nil, keyEquivalent: "")
        let glowMenu = NSMenu()
        let onItem = NSMenuItem(title: "Açık (%\(Self.highCharge)+ yeşil, %\(Self.lowCharge)− kırmızı)",
                                action: #selector(toggleGlow), keyEquivalent: "")
        onItem.target = self
        onItem.state = glowEnabled ? .on : .off
        glowMenu.addItem(onItem)
        let smartItem = NSMenuItem(title: "Fişten çekince yeşil, takınca kırmızı sönsün",
                                   action: #selector(toggleGlowSmart), keyEquivalent: "")
        smartItem.target = self
        smartItem.state = glowSmart ? .on : .off
        smartItem.isEnabled = glowEnabled
        glowMenu.addItem(smartItem)
        glowMenu.addItem(.separator())
        for (title, color) in [("Yeşili dene (4 sn)", Self.highColor), ("Kırmızıyı dene (4 sn)", Self.lowColor)] {
            let item = NSMenuItem(title: title, action: #selector(previewGlow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = color
            glowMenu.addItem(item)
        }
        glowItem.submenu = glowMenu
        menu.addItem(glowItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "Girişte otomatik başlat", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(loginItem)

        let about = NSMenuItem(title: "FullMod hakkında", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        menu.addItem(NSMenuItem(title: "Çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
    }

    /// Otomatik / Orta / Tam güç kademeleri.
    func addFanModeSection(to menu: NSMenu) {
        let header = NSMenuItem(title: "Fan kademesi", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let range = snapshot.fans.first.flatMap { fan -> (Double, Double)? in
            guard let min = fan.minRPM, let max = fan.maxRPM else { return nil }
            return (min, max)
        }
        let installed = FanControl.isHelperInstalled
        let rule = fanRule
        let ruleActive = rule != .off

        for mode in FanMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(setFanMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == (ruleActive ? ruleStep : fanMode) ? .on : .off
            item.isEnabled = installed && !ruleActive
            if let range, let target = mode.targetRPM(min: range.0, max: range.1) {
                item.title = "\(mode.title)  ·  \(Int(target.rounded())) rpm"
            }
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let ruleItem = NSMenuItem(title: "Sıcaklığa göre otomatik", action: nil, keyEquivalent: "")
        let ruleMenu = NSMenu()
        for option in FanRule.allCases {
            let item = NSMenuItem(title: option.title, action: #selector(setFanRule(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == rule ? .on : .off
            item.isEnabled = installed
            ruleMenu.addItem(item)
            if let detail = option.detail { ruleMenu.addItem(subtitle(detail)) }
        }
        ruleItem.submenu = ruleMenu
        submenu.addItem(ruleItem)

        if ruleActive {
            var line = "kural şu an: \(ruleStep.title)"
            if let temperature = snapshot.headline { line += String(format: " (%.0f °C)", temperature) }
            submenu.addItem(subtitle(line))
        }

        submenu.addItem(.separator())

        if installed {
            if fanCommandFailed { submenu.addItem(subtitle("Yardımcı komutu kabul etmedi")) }
            let remove = NSMenuItem(title: "Fan kontrolünü kaldır…", action: #selector(uninstallHelper), keyEquivalent: "")
            remove.target = self
            submenu.addItem(remove)
        } else {
            submenu.addItem(subtitle("Fan kademesini değiştirmek için yardımcı gerekiyor"))
            let install = NSMenuItem(title: "Fan kontrolünü kur…", action: #selector(installHelper), keyEquivalent: "")
            install.target = self
            submenu.addItem(install)
        }

        header.submenu = submenu
        menu.addItem(header)
    }


    static let labelFont = NSFont.menuFont(ofSize: 0)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)

    func measureColumn(for rows: [(String, String)], atLeast minimum: CGFloat = 0) {
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        let labels = rows.map { width($0.0, Self.labelFont) }.max() ?? 0
        let values = rows.map { width($0.1, Self.valueFont) }.max() ?? 0
        valueColumn = max(minimum, ceil(labels + 26 + values))
    }

    func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        item.isEnabled = false
        return item
    }

    /// Sol tarafta etiket, sağ tarafta değer olan tıklanamaz bir satır.
    func rowTitle(_ label: String, _ value: String, tint: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString(string: label, attributes: [.font: Self.labelFont])
        text.append(NSAttributedString(string: "\t" + value, attributes: [.font: Self.valueFont, .foregroundColor: tint]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: valueColumn, options: [:])]
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        return text
    }

    func row(_ label: String, _ value: String, tint: NSColor = .labelColor) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = rowTitle(label, value, tint: tint)
        item.isEnabled = false
        return item
    }

    func subtitle(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: "    " + text, attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        item.isEnabled = false
        return item
    }
}
