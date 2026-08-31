import AppKit

extension AppDelegate {
    // MARK: - Eylemler

    @objc func setInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        interval = seconds
    }

    @objc func toggleModule(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let module = Module(rawValue: raw) else { return }
        var modules = enabledModules
        if modules.contains(module) {
            // Menü çubuğu tamamen boş kalmasın.
            guard modules.count > 1 else { return }
            modules.remove(module)
        } else {
            modules.insert(module)
        }
        enabledModules = modules
    }

    @objc func toggleColorful() { colorful.toggle() }
    @objc func openClipboard() { clipboard.togglePopup() }
    @objc func runLaunchItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let item = launcher.items.first(where: { $0.id.uuidString == id }) else { return }
        launcher.run(item)
    }
    @objc func pasteClipboardItem(_ sender: NSMenuItem) {
        guard let hash = sender.representedObject as? String else { return }
        clipboard.pasteFromMenu(hash: hash)
    }
    @objc func setClipboardLimit(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? Int else { return }
        clipboard.store.config.maxItems = n
        clipboard.store.saveConfig()
        clipboard.store.trim()
    }
    @objc func clearClipboard() {
        let alert = NSAlert()
        alert.messageText = "Pano geçmişi silinsin mi?"
        alert.informativeText = "\(clipboard.store.items.count) kayıt. Geri dönüşü yok."
        alert.addButton(withTitle: "Sil")
        alert.addButton(withTitle: "Vazgeç")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { clipboard.store.clear() }
    }
    @objc func openClipboardConfig() { NSWorkspace.shared.open(clipboard.store.confFile) }
    @objc func toggleReverseScroll() { mouse.reverseScroll.toggle() }
    @objc func toggleCloseQuits() { mouse.closeQuits.toggle() }
    @objc func askAccessibility() { MouseTweaks.askPermission() }
    @objc func toggleGlow() { glowEnabled.toggle() }
    @objc func toggleGlowSmart() { glowSmart.toggle() }

    @objc func previewGlow(_ sender: NSMenuItem) {
        guard let color = sender.representedObject as? NSColor else { return }
        preview(color)
    }

    @objc func setFanMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = FanMode(rawValue: raw) else { return }
        fanMode = mode
    }

    @objc func setFanRule(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let rule = FanRule(rawValue: raw) else { return }
        // Kural kapatılırken kademeyi elle seçilene geri bırak.
        if rule == .off { ruleStep = .auto }
        fanRule = rule
    }

    @objc func installHelper() {
        runPrivileged(script: "install-helper.sh", prompt: "FullMod fan kontrolü yardımcısını kuracak")
    }

    @objc func uninstallHelper() {
        fanMode = .auto
        runPrivileged(script: "uninstall-helper.sh", prompt: "FullMod fan kontrolü yardımcısını kaldıracak")
    }

    @objc func showAbout() { About.show() }

    @objc func toggleLoginItem() { LoginItem.setEnabled(!LoginItem.isEnabled) }
}
