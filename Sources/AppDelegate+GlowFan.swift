import AppKit

extension AppDelegate {
    // MARK: - Şarj çerçevesi

    func updateEdgeGlow() {
        // Önizleme sürerken periyodik yenileme çerçeveyi kapatmasın.
        if let previewUntil, previewUntil > Date() { return }
        previewUntil = nil

        guard glowEnabled, let battery else { return edgeGlow.hide() }

        if battery.percent >= Self.highCharge, !glowSmart || battery.isPlugged {
            edgeGlow.show(Self.highColor)
        } else if battery.percent <= Self.lowCharge, !glowSmart || !battery.isPlugged {
            edgeGlow.show(Self.lowColor)
        } else {
            edgeGlow.hide()
        }
    }

    /// Eşikleri beklemeden çerçeveyi görmek için: birkaç saniyeliğine gösterir.
    func preview(_ color: NSColor) {
        let duration: TimeInterval = 4
        previewUntil = Date().addingTimeInterval(duration)
        edgeGlow.show(color)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.previewUntil = nil
            self?.updateEdgeGlow()
        }
    }

    // MARK: - Fan kademesi

    /// Kural açıksa kademeyi sıcaklık belirler, değilse menüden seçilen geçerli.
    func effectiveFanMode() -> FanMode {
        guard fanRule != .off, let temperature = snapshot.headline else { return fanMode }
        ruleStep = fanRule.mode(at: temperature, current: ruleStep)
        return ruleStep
    }

    func applyFanMode(force: Bool = false) {
        let mode = effectiveFanMode()
        // Otomatikte watchdog beslemeye gerek yok; ama kademe otomatiğe *düştüyse*
        // bunu yardımcıya bir kez bildirmek gerekiyor.
        guard force || mode != .auto || lastAppliedMode != mode else { return }
        guard FanControl.isHelperInstalled else {
            fanCommandFailed = force
            return
        }
        lastAppliedMode = mode
        FanControl.apply(mode) { [weak self] reply in
            let ok = reply?.hasPrefix("ok") ?? false
            self?.fanCommandFailed = !ok
            // Başarısızsa bir sonraki turda yeniden denensin.
            if !ok { self?.lastAppliedMode = nil }
        }
    }

    /// Yardımcı kurulum/kaldırma betiğini yönetici yetkisiyle çalıştırır.
    func runPrivileged(script: String, prompt: String) {
        guard let path = Bundle.main.resourcePath.map({ $0 + "/" + script }) else { return }
        let source = "do shell script \"\(path)\" with administrator privileges "
                   + "with prompt \"\(prompt)\""
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            DispatchQueue.main.async { [weak self] in
                self?.fanCommandFailed = false
                self?.refresh()
            }
        }
    }
}
