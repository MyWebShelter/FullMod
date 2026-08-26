import Foundation

// FullMod yardımcı daemon'u: SMC'ye yazma yetkisi gerektiren tek parça burası.
// Uygulama (root değil) bir Unix soketi üzerinden bu daemon'a komut yollar.
//
// Güvenlik ağı: uygulama çökerse ya da kapanırsa daemon fanı kendiliğinden
// otomatiğe döndürür (watchdog). Yalnızca fan anahtarlarına yazar.

private let socketPath = "/var/run/fullmod.sock"
/// Uygulamadan bu kadar süre haber gelmezse fan otomatiğe döner.
private let watchdogSeconds: TimeInterval = 30
/// Rampa hızı: saniyede kaç puan (yüzde) değişsin. 8 → sıfırdan tam güce ~12 sn.
private let rampPerSecond: Double = 8
/// Döngü adımı. Rampanın pürüzsüz olması için saniyeden kısa.
private let tickSeconds: TimeInterval = 0.25

guard getuid() == 0 else {
    FileHandle.standardError.write(Data("fullmodd root olarak çalışmalı\n".utf8))
    exit(1)
}

// MARK: - Fan durumu

/// İstenen kademe (0–100). nil ise fan firmware'e bırakılacak demek.
private var targetLevel: Double?
/// Şu an gerçekten yazılı olan kademe. Hedefe rampayla yaklaşır.
private var currentLevel: Double?
private var lastCommand = Date()

/// Makinedeki fan sayısı. Sabit, bir kez okunur.
private let fanCount = Int(SMC.shared.readNumber("FNum") ?? 0)

private func range(of fan: Int) -> (min: Double, max: Double)? {
    guard let min = SMC.shared.readNumber("F\(fan)Mn"),
          let max = SMC.shared.readNumber("F\(fan)Mx"),
          max > min else { return nil }
    return (min, max)
}

/// Fanın o anki devrinden kademe tahmini. Rampaya buradan başlanır ki
/// zaten dönen bir fan önce yavaşlayıp sonra hızlanmasın.
private func measuredLevel() -> Double {
    for fan in 0..<fanCount {
        guard let range = range(of: fan),
              let rpm = SMC.shared.readNumber("F\(fan)Ac"), rpm > 0 else { continue }
        let level = (rpm - range.min) / (range.max - range.min) * 100
        return Swift.min(Swift.max(level, 0), 100)
    }
    return 0
}

/// Her fanı kendi aralığında verilen yüzdeye sabitler. En az biri kabul ederse başarılı.
@discardableResult
private func write(level: Double) -> Bool {
    var any = false
    for fan in 0..<fanCount {
        guard let range = range(of: fan) else { continue }
        let rpm = range.min + (range.max - range.min) * (level / 100)
        guard SMC.shared.writeUInt8("F\(fan)md", 1).ok else { continue }
        if SMC.shared.writeFloat("F\(fan)Tg", Float(rpm)).ok { any = true }
    }
    return any
}

/// Kontrolü firmware'e geri verir (rampasız, anında).
@discardableResult
private func releaseToFirmware() -> Bool {
    var any = false
    for fan in 0..<Swift.max(fanCount, 1) where SMC.shared.writeUInt8("F\(fan)md", 0).ok {
        any = true
    }
    targetLevel = nil
    currentLevel = nil
    return any
}

/// Hedefi belirler; asıl yazma rampa adımlarında olur.
private func setLevel(_ requested: Double) -> Double? {
    guard fanCount > 0 else { return nil }
    let level = Swift.min(Swift.max(requested, 0), 100)

    if currentLevel == nil {
        // İlk kez ele alıyoruz: fan nerdeyse oradan başla.
        currentLevel = measuredLevel()
        guard write(level: currentLevel ?? 0) else {
            releaseToFirmware()
            return nil
        }
    }
    targetLevel = level
    lastCommand = Date()
    return level
}

/// Rampayı bir adım ilerletir ve hedefi tazeler.
/// Tazeleme şart: firmware kontrolü ~1 saniyede geri alıyor.
private func advance(_ elapsed: TimeInterval) {
    guard var level = currentLevel else { return }

    if let targetLevel {
        let step = rampPerSecond * elapsed
        if abs(targetLevel - level) <= step {
            level = targetLevel
        } else {
            level += targetLevel > level ? step : -step
        }
        currentLevel = level
        write(level: level)
    } else {
        // Otomatiğe dönüş de rampalı: önce en alta in, sonra firmware'e bırak.
        let step = rampPerSecond * elapsed
        if level <= step {
            releaseToFirmware()
        } else {
            level -= step
            currentLevel = level
            write(level: level)
        }
    }
}

// Ne şekilde sonlanırsak sonlanalım fanı firmware'e geri bırak.
private func revertAndExit(_ code: Int32) -> Never {
    releaseToFirmware()
    unlink(socketPath)
    exit(code)
}
signal(SIGTERM) { _ in revertAndExit(0) }
signal(SIGINT) { _ in revertAndExit(0) }
signal(SIGPIPE, SIG_IGN)

// MARK: - Komutlar

private func handle(_ line: String) -> String {
    let parts = line.split(separator: " ").map(String.init)
    switch parts.first ?? "" {
    case "auto":
        lastCommand = Date()
        if currentLevel == nil {
            // Zaten firmware'de; yine de modu sıfırla ki artık kalıntı olmasın.
            releaseToFirmware()
        } else {
            // Hedefi kaldır: rampa aşağı inip kontrolü bırakacak.
            targetLevel = nil
        }
        return "ok auto"

    case "level":
        guard parts.count > 1, let requested = Double(parts[1]) else { return "err eksik-deger" }
        guard let applied = setLevel(requested) else { return "err yazma-reddedildi" }
        return "ok level \(Int(applied))"

    case "status":
        let target = targetLevel.map { String(Int($0)) } ?? "-"
        let current = currentLevel.map { String(Int($0)) } ?? "-"
        var line = "ok status fans=\(fanCount) hedef=\(target) simdi=\(current)"
        for fan in 0..<fanCount {
            let mode = SMC.shared.readNumber("F\(fan)md").map { Int($0) } ?? -1
            let rpm = SMC.shared.readNumber("F\(fan)Ac") ?? 0
            let tg = SMC.shared.readNumber("F\(fan)Tg") ?? 0
            let range = range(of: fan) ?? (0, 0)
            line += " | f\(fan): mode=\(mode) rpm=\(Int(rpm)) target=\(Int(tg))"
                  + " min=\(Int(range.min)) max=\(Int(range.max))"
        }
        return line

    default:
        return "err bilinmeyen-komut"
    }
}

// MARK: - Soket

private func makeListener() -> Int32 {
    unlink(socketPath)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { exit(1) }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathSize = MemoryLayout.size(ofValue: addr.sun_path)
    socketPath.withCString { source in
        withUnsafeMutablePointer(to: &addr.sun_path) { tuple in
            tuple.withMemoryRebound(to: CChar.self, capacity: pathSize) { destination in
                _ = strlcpy(destination, source, pathSize)
            }
        }
    }

    let bound = withUnsafePointer(to: &addr) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
            bind(fd, generic, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bound == 0, listen(fd, 4) == 0 else { exit(1) }

    // Yalnızca admin grubundaki kullanıcılar komut verebilsin.
    chmod(socketPath, 0o660)
    if let group = getgrnam("admin") {
        chown(socketPath, 0, group.pointee.gr_gid)
    }
    return fd
}

private let listener = makeListener()
private var lastTick = Date()

while true {
    var descriptor = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
    let ready = poll(&descriptor, 1, Int32(tickSeconds * 1000))

    let now = Date()
    let elapsed = now.timeIntervalSince(lastTick)
    if elapsed >= tickSeconds * 0.8 {
        lastTick = now

        // Uygulamadan haber kesildiyse fanı firmware'e geri ver.
        if currentLevel != nil, now.timeIntervalSince(lastCommand) > watchdogSeconds {
            targetLevel = nil
        }
        advance(elapsed)
    }

    guard ready > 0 else { continue }
    let client = accept(listener, nil, nil)
    guard client >= 0 else { continue }
    defer { close(client) }

    var buffer = [UInt8](repeating: 0, count: 128)
    let count = recv(client, &buffer, buffer.count, 0)
    guard count > 0 else { continue }

    let line = String(decoding: buffer[0..<count], as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    var reply = handle(line) + "\n"
    _ = reply.withUTF8 { send(client, $0.baseAddress, $0.count, 0) }
}
