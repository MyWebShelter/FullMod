import Foundation
import IOKit

// Ham SMC (System Management Controller) erişimi.
// Okuma root gerektirmez; yazma (yalnızca fan anahtarları, yalnızca yardımcı
// daemon tarafından kullanılır) root ister.

typealias SMCBytes = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)

private struct SMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

private struct SMCPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

private struct SMCKeyInfoData {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
}

private struct SMCParamStruct {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimitData = SMCPLimitData()
    var keyInfo = SMCKeyInfoData()
    var padding: UInt16 = 0
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                           0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

private let kSMCHandleYPCEvent: UInt32 = 2
private let kSMCReadKey: UInt8 = 5
private let kSMCGetKeyInfo: UInt8 = 9
private let kSMCWriteKey: UInt8 = 6
private let kSMCGetKeyFromIndex: UInt8 = 8

final class SMC {
    static let shared = SMC()

    private var connection: io_connect_t = 0
    private(set) var isOpen = false

    private init() {
        open()
    }

    private func open() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        isOpen = IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess
    }

    // MARK: - Anahtar okuma

    struct RawValue {
        let type: String
        let bytes: [UInt8]
    }

    /// Anahtarın boyutu ve tipi değişmez; bir kez sorulur, sonra her okuma tek çağrı.
    private var keyInfoCache: [UInt32: SMCKeyInfoData] = [:]

    private func keyInfo(_ code: UInt32) -> SMCKeyInfoData? {
        if let cached = keyInfoCache[code] { return cached }
        var info = SMCParamStruct()
        info.key = code
        info.data8 = kSMCGetKeyInfo
        guard let infoOut = call(info), infoOut.result == 0 else { return nil }
        keyInfoCache[code] = infoOut.keyInfo
        return infoOut.keyInfo
    }

    func read(_ key: String) -> RawValue? {
        guard isOpen else { return nil }
        let code = SMC.fourCharCode(key)
        guard let info = keyInfo(code) else { return nil }

        let size = Int(info.dataSize)
        guard size > 0, size <= 32 else { return nil }

        var readInput = SMCParamStruct()
        readInput.key = code
        readInput.keyInfo.dataSize = info.dataSize
        readInput.data8 = kSMCReadKey
        guard let readOut = call(readInput), readOut.result == 0 else { return nil }

        let bytes = withUnsafeBytes(of: readOut.bytes) { Array($0.prefix(size)) }
        return RawValue(type: SMC.fourCharString(info.dataType), bytes: bytes)
    }

    /// SMC'deki tüm anahtar adları (keşif için; bir kez çağrılır).
    func allKeys() -> [String] {
        guard isOpen, let count = readNumber("#KEY") else { return [] }
        var keys: [String] = []
        for index in 0..<Int(count) {
            var input = SMCParamStruct()
            input.data8 = kSMCGetKeyFromIndex
            input.data32 = UInt32(index)
            guard let out = call(input), out.result == 0 else { continue }
            keys.append(SMC.fourCharString(out.key))
        }
        return keys
    }

    /// Anahtarı sayısal değere çevirir; tip bilinmiyorsa nil.
    func readNumber(_ key: String) -> Double? {
        guard let raw = read(key) else { return nil }
        return SMC.decode(raw)
    }

    // MARK: - Anahtar yazma (root gerekir)

    /// SMC'nin yazma çağrısına verdiği sonuç kodu; 0 = kabul.
    struct WriteResult {
        let ok: Bool
        let code: UInt8
    }

    /// Bir "ui8" anahtarına yazar.
    func writeUInt8(_ key: String, _ value: UInt8) -> WriteResult {
        guard isOpen else { return WriteResult(ok: false, code: 255) }
        var input = SMCParamStruct()
        input.key = SMC.fourCharCode(key)
        input.keyInfo.dataSize = 1
        input.data8 = kSMCWriteKey
        input.bytes.0 = value
        guard let out = call(input) else { return WriteResult(ok: false, code: 254) }
        return WriteResult(ok: out.result == 0, code: out.result)
    }

    /// Bir "flt" anahtarına yazar.
    func writeFloat(_ key: String, _ value: Float) -> WriteResult {
        guard isOpen else { return WriteResult(ok: false, code: 255) }
        var input = SMCParamStruct()
        input.key = SMC.fourCharCode(key)
        input.keyInfo.dataSize = 4
        input.data8 = kSMCWriteKey
        let bits = value.bitPattern
        input.bytes.0 = UInt8(truncatingIfNeeded: bits)
        input.bytes.1 = UInt8(truncatingIfNeeded: bits >> 8)
        input.bytes.2 = UInt8(truncatingIfNeeded: bits >> 16)
        input.bytes.3 = UInt8(truncatingIfNeeded: bits >> 24)
        guard let out = call(input) else { return WriteResult(ok: false, code: 254) }
        return WriteResult(ok: out.result == 0, code: out.result)
    }

    private func call(_ input: SMCParamStruct) -> SMCParamStruct? {
        var inputCopy = input
        var output = SMCParamStruct()
        var outputSize = MemoryLayout<SMCParamStruct>.stride
        let result = IOConnectCallStructMethod(connection,
                                              kSMCHandleYPCEvent,
                                              &inputCopy,
                                              MemoryLayout<SMCParamStruct>.stride,
                                              &output,
                                              &outputSize)
        return result == kIOReturnSuccess ? output : nil
    }

    // MARK: - Kodlama yardımcıları

    private static func fourCharCode(_ string: String) -> UInt32 {
        var code: UInt32 = 0
        for byte in string.utf8.prefix(4) {
            code = (code << 8) | UInt32(byte)
        }
        return code
    }

    private static func fourCharString(_ code: UInt32) -> String {
        let bytes = [UInt8(truncatingIfNeeded: code >> 24),
                     UInt8(truncatingIfNeeded: code >> 16),
                     UInt8(truncatingIfNeeded: code >> 8),
                     UInt8(truncatingIfNeeded: code)]
        return String(decoding: bytes, as: UTF8.self)
    }

    /// SMC tip kodlarını Double'a çevirir. Apple Silicon çoğunlukla "flt " kullanır,
    /// Intel'den miras kalan "fpe2"/"sp78" de destekleniyor.
    private static func decode(_ raw: RawValue) -> Double? {
        let b = raw.bytes
        switch raw.type.trimmingCharacters(in: .whitespaces) {
        case "ui8":
            guard b.count >= 1 else { return nil }
            return Double(b[0])
        case "ui16":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "ui32":
            guard b.count >= 4 else { return nil }
            return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        case "flt":
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            return Double(Float(bitPattern: bits))
        case "fpe2":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4.0
        case "fp2e":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 16384.0
        case "sp78":
            guard b.count >= 2 else { return nil }
            return Double(Int8(bitPattern: b[0])) + Double(b[1]) / 256.0
        default:
            return nil
        }
    }
}
