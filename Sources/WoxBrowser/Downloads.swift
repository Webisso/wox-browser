import AppKit
import CoreServices
import Observation
import UniformTypeIdentifiers
import WebKit

/// Tek bir indirme; süren ya da geçmişte kalan.
@Observable
final class DownloadItem: Identifiable {
    enum State: String, Codable { case running, finished, failed, cancelled }

    struct Record: Codable {
        var id = UUID()
        var name: String
        var source: URL?
        var file: URL?
        var date = Date.now
        var size: Int64 = 0
        var state = State.running
        var error: String?
    }

    fileprivate(set) var record: Record
    fileprivate(set) var fraction = 0.0
    fileprivate(set) var received: Int64 = 0
    @ObservationIgnored fileprivate var download: WKDownload?
    @ObservationIgnored fileprivate var observer: NSKeyValueObservation?
    /// İndirme bitene kadar kullanılan geçici dosya.
    @ObservationIgnored fileprivate var partial: URL?
    /// İndirme bitince, başarısız ya da iptal olunca çağrılır.
    @ObservationIgnored var onEnd: (() -> Void)?

    var id: UUID { record.id }
    var isRunning: Bool { record.state == .running }
    var fileExists: Bool { record.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    var icon: NSImage {
        if fileExists, let path = record.file?.path { return NSWorkspace.shared.icon(forFile: path) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: (record.name as NSString).pathExtension) ?? .data)
    }

    var status: String {
        let size = { (n: Int64) in ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        switch record.state {
        case .running: return record.size > 0 ? "\(size(received)) / \(size(record.size))" : size(received)
        case .finished: return fileExists ? size(record.size) : "Taşınmış veya silinmiş"
        case .failed: return record.error ?? "Başarısız"
        case .cancelled: return "İptal edildi"
        }
    }

    init(_ record: Record) { self.record = record }
}

/// Bir profilin indirmeleri ve indirme geçmişi.
@Observable
final class DownloadStore: NSObject, WKDownloadDelegate {
    private(set) var items: [DownloadItem]
    @ObservationIgnored private let file: JSONFile<[DownloadItem.Record]>?
    @ObservationIgnored private let settings: AppSettings

    var running: [DownloadItem] { items.filter(\.isRunning) }

    init(file: JSONFile<[DownloadItem.Record]>? = nil, settings: AppSettings = AppSettings()) {
        self.file = file
        self.settings = settings
        items = (file?.load() ?? []).map { r in
            var r = r
            if r.state == .running { r.state = .failed; r.error = "Yarıda kaldı" }
            return DownloadItem(r)
        }
    }

    @discardableResult
    func start(_ download: WKDownload) -> DownloadItem {
        let source = download.originalRequest?.url
        let item = DownloadItem(.init(name: source?.lastPathComponent ?? "indirme", source: source))
        item.download = download
        item.observer = download.progress.observe(\.completedUnitCount) { [weak item] p, _ in
            let done = p.completedUnitCount, total = p.totalUnitCount
            Task { @MainActor in
                guard let item, item.isRunning else { return }
                item.received = done
                if total > 0 { item.record.size = total; item.fraction = Double(done) / Double(total) }
            }
        }
        download.delegate = self
        items.insert(item, at: 0)
        return item
    }

    /// Uygulamanın ürettiği bir dosyayı indirilenlere yazar. Kullanıcı vazgeçerse nil.
    func save(_ data: Data, as name: String) async -> DownloadItem? {
        let folder = Self.folder(settings)
        var target = Self.freeURL(for: Self.safeName(name), in: folder)
        if settings.values.asksDownloadLocation {
            let panel = NSSavePanel()
            panel.directoryURL = folder
            panel.nameFieldStringValue = target.lastPathComponent
            guard await panel.begin() == .OK, let chosen = panel.url else { return nil }
            target = chosen
        }
        let item = DownloadItem(.init(name: target.lastPathComponent, file: target, size: Int64(data.count), state: .finished))
        do { try data.write(to: target, options: .atomic) } catch {
            item.record.state = .failed
            item.record.error = error.localizedDescription
        }
        items.insert(item, at: 0)
        save()
        return item
    }

    /// Yeniden indirme; istek bu profilin çerezleriyle gider.
    func retry(_ item: DownloadItem, using webView: WKWebView) async -> DownloadItem? {
        guard let source = item.record.source, !item.isRunning else { return nil }
        items.removeAll { $0 === item }
        return start(await webView.startDownload(using: URLRequest(url: source)))
    }

    func cancel(_ item: DownloadItem) {
        item.download?.cancel { _ in }
        finish(item, .cancelled)
    }

    func cancelAll() { running.forEach(cancel) }

    /// Yalnızca listeden siler; dosyaya dokunmaz.
    func remove(_ item: DownloadItem) {
        if item.isRunning { cancel(item) }
        items.removeAll { $0 === item }
        save()
    }

    func clearFinished() {
        items.removeAll { !$0.isRunning }
        save()
    }

    // MARK: Dosya yeri

    static func folder(_ settings: AppSettings) -> URL {
        let custom = settings.values.downloadFolder
        var isFolder: ObjCBool = false
        if !custom.isEmpty, FileManager.default.fileExists(atPath: custom, isDirectory: &isFolder), isFolder.boolValue {
            return URL(filePath: custom)
        }
        return .downloadsDirectory
    }

    /// Sitenin önerdiği ad klasör dışına çıkamaz ve gizli dosya olamaz.
    static func safeName(_ suggested: String) -> String {
        let cleaned = String(suggested.map { "/:\\\0\n\r".contains($0) ? "_" : $0 })
        let trimmed = cleaned.drop { $0 == "." || $0 == " " }
        return trimmed.isEmpty ? "indirme" : String(trimmed.suffix(200))
    }

    /// Aynı ad varsa "dosya 2.zip" gibi boş bir ad bulur.
    static func freeURL(for name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = folder.appending(path: name), n = 2
        while FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: url.path + partialSuffix) {
            url = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return url
    }

    private static let partialSuffix = ".indiriliyor"

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let item = item(download) else { return nil }
        let folder = Self.folder(settings)
        var target = Self.freeURL(for: Self.safeName(suggestedFilename), in: folder)
        if settings.values.asksDownloadLocation {
            let panel = NSSavePanel()
            panel.directoryURL = folder
            panel.nameFieldStringValue = target.lastPathComponent
            guard await panel.begin() == .OK, let chosen = panel.url else {
                finish(item, .cancelled)
                return nil
            }
            target = chosen
        }
        item.record.name = target.lastPathComponent
        item.record.file = target
        item.record.source = response.url ?? item.record.source
        if response.expectedContentLength > 0 { item.record.size = response.expectedContentLength }
        let partial = URL(filePath: target.path + Self.partialSuffix)
        try? FileManager.default.removeItem(at: partial)
        item.partial = partial
        save()
        return partial
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(download), let partial = item.partial, let target = item.record.file else { return }
        do {
            // macOS'un indirilen dosyalar için yaptığı güvenlik denetimi bu işaretle çalışır.
            var file = partial
            var values = URLResourceValues()
            values.quarantineProperties = [
                kLSQuarantineAgentNameKey as String: "WoxBrowser",
                kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            ]
            try file.setResourceValues(values)
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: partial)   // kullanıcı üzerine yazmayı seçti
            } else {
                try FileManager.default.moveItem(at: partial, to: target)
            }
            item.partial = nil
            let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            item.record.size = Int64(size)
            item.fraction = 1
            finish(item, .finished)
        } catch {
            item.record.error = error.localizedDescription
            finish(item, .failed)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(download) else { return }
        item.record.error = error.localizedDescription
        finish(item, .failed)
    }

    private func item(_ download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    private func finish(_ item: DownloadItem, _ state: DownloadItem.State) {
        item.record.state = state
        item.observer = nil
        item.download = nil
        if let partial = item.partial { try? FileManager.default.removeItem(at: partial) }
        item.partial = nil
        save()
        item.onEnd?()
        item.onEnd = nil
    }

    private func save() {
        // Geçmiş sınırsız büyümesin.
        if items.count > 1000 { items.removeLast(items.count - 1000) }
        do { try file?.save(items.map(\.record)) } catch { NSLog("İndirme geçmişi kaydedilemedi: \(error)") }
    }
}
