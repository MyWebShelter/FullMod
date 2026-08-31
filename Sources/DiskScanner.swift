import Foundation
import CryptoKit

/// Disk analizi: bir klasörün altındaki her şeyi tarar, klasör ağacı ve dosya listeleri çıkarır.
/// Bellek şişmesin diye 1 MB altındaki dosyalar ağaçta tek tek tutulmaz, klasöre toplanır.
final class DiskNode: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
    let isDirectory: Bool
    var size: UInt64 = 0
    var children: [DiskNode]?    // nil = dosya
    var smallFilesSize: UInt64 = 0
    var smallFilesCount = 0
    var accessed: Date?
    var modified: Date?
    weak var parent: DiskNode?

    init(name: String, url: URL, isDirectory: Bool, parent: DiskNode?) {
        self.name = name; self.url = url; self.isDirectory = isDirectory; self.parent = parent
        children = isDirectory ? [] : nil
    }

    /// Alt öğeler büyükten küçüğe; küçük dosyalar tek satırda.
    var sortedChildren: [DiskNode]? {
        guard var list = children else { return nil }
        if smallFilesCount > 0 {
            let other = DiskNode(name: "\(smallFilesCount) küçük dosya (1 MB altı)", url: url, isDirectory: false, parent: self)
            other.size = smallFilesSize
            list.append(other)
        }
        return list.sorted { $0.size > $1.size }
    }
}

struct DiskFile: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let size: UInt64
    let accessed: Date?
    let modified: Date?
    var name: String { url.lastPathComponent }
    var folder: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
    var kind: FileKind { FileKind.of(url) }
}

/// Dosya türü (uzantıdan).
enum FileKind: String, CaseIterable, Identifiable {
    case video = "Video", image = "Resim", audio = "Ses", archive = "Arşiv", diskImage = "Disk görüntüsü",
         document = "Belge", code = "Kod", app = "Uygulama", other = "Diğer"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .video: return "film"
        case .image: return "photo"
        case .audio: return "music.note"
        case .archive: return "doc.zipper"
        case .diskImage: return "opticaldisc"
        case .document: return "doc.text"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .app: return "app"
        case .other: return "doc"
        }
    }
    static func of(_ url: URL) -> FileKind {
        let e = url.pathExtension.lowercased()
        switch e {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "wmv", "flv", "mts", "m2ts": return .video
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "tif", "raw", "cr2", "arw", "dng", "webp", "bmp", "psd", "svg": return .image
        case "mp3", "m4a", "wav", "aac", "flac", "aiff", "ogg", "alac": return .audio
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "pkg": return .archive
        case "dmg", "iso", "img", "sparseimage", "sparsebundle", "vdi", "vmdk", "qcow2": return .diskImage
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "pages", "numbers", "key", "txt", "rtf", "md", "epub": return .document
        case "swift", "py", "js", "ts", "c", "cpp", "h", "java", "go", "rs", "rb", "json", "xml", "yaml", "yml", "html", "css", "sh": return .code
        case "app", "ipa", "apk": return .app
        default: return .other
        }
    }
}

struct DuplicateGroup: Identifiable {
    let id = UUID()
    let size: UInt64
    let files: [DiskFile]
    var wasted: UInt64 { size * UInt64(max(0, files.count - 1)) }
}

final class DiskScanner: ObservableObject {
    @Published var root: DiskNode?
    @Published var isScanning = false
    @Published var scannedCount = 0
    @Published var scannedBytes: UInt64 = 0
    @Published var largest: [DiskFile] = []
    @Published var duplicates: [DuplicateGroup] = []
    @Published var isFindingDuplicates = false
    @Published var error: String?

    /// 1 MB ve üstü tüm dosyalar (filtreler bunun üstünde çalışır).
    private(set) var files: [DiskFile] = []
    private var cancelled = false
    private let queue = DispatchQueue(label: "com.fullmod.diskscan", qos: .userInitiated)
    static let smallLimit: UInt64 = 1_048_576

    func scan(_ folder: URL) {
        cancel()
        cancelled = false
        isScanning = true
        scannedCount = 0
        scannedBytes = 0
        root = nil
        duplicates = []
        error = nil
        queue.async { [weak self] in self?.run(folder) }
    }

    func cancel() { cancelled = true }

    private func run(_ folder: URL) {
        let rootNode = DiskNode(name: folder.lastPathComponent, url: folder, isDirectory: true, parent: nil)
        var nodes: [String: DiskNode] = [folder.path: rootNode]
        var collected: [DiskFile] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                                      .contentAccessDateKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                              options: [], errorHandler: { _, _ in true }) else {
            DispatchQueue.main.async { self.isScanning = false; self.error = "Klasör okunamadı" }
            return
        }
        var count = 0
        var total: UInt64 = 0
        var lastReport = Date()

        for case let url as URL in enumerator {
            if cancelled { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            let parentPath = url.deletingLastPathComponent().path
            let parent = nodes[parentPath] ?? rootNode
            if values.isDirectory == true {
                let node = DiskNode(name: url.lastPathComponent, url: url, isDirectory: true, parent: parent)
                nodes[url.path] = node
                parent.children?.append(node)
            } else {
                let size = UInt64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                total += size
                if size >= Self.smallLimit {
                    let node = DiskNode(name: url.lastPathComponent, url: url, isDirectory: false, parent: parent)
                    node.size = size
                    node.accessed = values.contentAccessDate
                    node.modified = values.contentModificationDate
                    parent.children?.append(node)
                    collected.append(DiskFile(url: url, size: size, accessed: values.contentAccessDate,
                                              modified: values.contentModificationDate))
                } else {
                    parent.smallFilesSize += size
                    parent.smallFilesCount += 1
                }
                // Boyutu yukarı doğru topla.
                var cursor: DiskNode? = parent
                while let node = cursor { node.size += size; cursor = node.parent }
            }
            count += 1
            if Date().timeIntervalSince(lastReport) > 0.5 {
                lastReport = Date()
                let c = count, t = total
                DispatchQueue.main.async { self.scannedCount = c; self.scannedBytes = t }
            }
        }

        let files = collected
        let largest = Array(files.sorted { $0.size > $1.size }.prefix(300))
        DispatchQueue.main.async {
            self.files = files
            self.root = self.cancelled ? nil : rootNode
            self.largest = largest
            self.scannedCount = count
            self.scannedBytes = total
            self.isScanning = false
        }
    }

    /// Verilen boyutun üstündeki dosyalar.
    func files(over bytes: UInt64) -> [DiskFile] {
        files.filter { $0.size >= bytes }.sorted { $0.size > $1.size }
    }

    /// Verilen gün sayısından uzun süredir açılmamış (yoksa değiştirilmemiş) dosyalar.
    func old(days: Int) -> [DiskFile] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        return files.filter { ($0.accessed ?? $0.modified ?? Date()) < cutoff }.sorted { $0.size > $1.size }
    }

    /// Aynı boyuttaki dosyaların ilk 4 MB'ının özeti karşılaştırılır; eşleşenler grup olur.
    func findDuplicates() {
        guard !isFindingDuplicates else { return }
        isFindingDuplicates = true
        let candidates = Dictionary(grouping: files, by: \.size).values.filter { $0.count > 1 }
        queue.async { [weak self] in
            var groups: [DuplicateGroup] = []
            for group in candidates {
                var byHash: [String: [DiskFile]] = [:]
                for file in group {
                    guard let handle = try? FileHandle(forReadingFrom: file.url) else { continue }
                    let data = handle.readData(ofLength: 4 * 1_048_576)
                    try? handle.close()
                    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    byHash[hash, default: []].append(file)
                }
                for (_, files) in byHash where files.count > 1 {
                    groups.append(DuplicateGroup(size: files[0].size, files: files))
                }
            }
            groups.sort { $0.wasted > $1.wasted }
            DispatchQueue.main.async { self?.duplicates = groups; self?.isFindingDuplicates = false }
        }
    }

    /// Dosyaları Çöp'e taşır ya da kalıcı siler; ağaç ve listeler güncellenir.
    @discardableResult
    func remove(_ urls: [URL], permanently: Bool) -> [String] {
        var errors: [String] = []
        for url in urls {
            do {
                if permanently { try FileManager.default.removeItem(at: url) }
                else { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            forget(url)
        }
        objectWillChange.send()
        return errors
    }

    private func forget(_ url: URL) {
        files.removeAll { $0.url == url || $0.url.path.hasPrefix(url.path + "/") }
        largest.removeAll { $0.url == url }
        duplicates = duplicates.compactMap { group in
            let rest = group.files.filter { $0.url != url }
            return rest.count > 1 ? DuplicateGroup(size: group.size, files: rest) : nil
        }
        guard let root else { return }
        if let node = find(url, in: root) {
            let size = node.size
            var cursor = node.parent
            cursor?.children?.removeAll { $0 === node }
            while let n = cursor { n.size = n.size >= size ? n.size - size : 0; cursor = n.parent }
        }
    }

    private func find(_ url: URL, in node: DiskNode) -> DiskNode? {
        if node.url == url { return node }
        guard node.isDirectory, url.path.hasPrefix(node.url.path) else { return nil }
        for child in node.children ?? [] { if let hit = find(url, in: child) { return hit } }
        return nil
    }
}
