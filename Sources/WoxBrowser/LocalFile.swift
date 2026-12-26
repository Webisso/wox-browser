import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Bilgisayardaki bir dosyanın sekmede nasıl gösterileceği.
enum LocalFile {
    enum Kind: Equatable {
        /// WebKit kendisi açar.
        case web
        /// Metin dosyaları; WebKit çoğunu tanımayıp indirmeye kalktığı için türünü biz söyleriz.
        case text(mime: String)
        /// Office belgesi, arşiv, klasör… macOS'un Hızlı Bakış'ı gösterir.
        case preview
    }

    private static let webTypes: Set = ["html", "htm", "xhtml", "webarchive", "svg", "pdf", "json",
                                        "png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "tiff", "tif", "bmp", "ico",
                                        "mp4", "m4v", "mov", "webm", "mp3", "m4a", "wav", "aac"]
    /// Daha büyük metinler sayfa olarak açılınca tarayıcıyı yorar.
    private static let textLimit = 50_000_000

    static func kind(_ url: URL) -> Kind {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        // Olmayan dosyada WebKit'in hata ekranı görünsün.
        guard let values else { return .web }
        if values.isDirectory == true { return .preview }
        let ext = url.pathExtension.lowercased()
        if webTypes.contains(ext) { return .web }
        guard ext != "rtf", (values.fileSize ?? 0) <= textLimit, let start = head(url) else { return .preview }
        let type = UTType(filenameExtension: ext)
        guard isText(start, known: type?.conforms(to: .text) == true) else { return .preview }
        return .text(mime: type?.conforms(to: .json) == true ? "application/json" : "text/plain")
    }

    private static func head(_ url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        return (try? file.read(upToCount: 8192)) ?? Data()
    }

    /// Uzantı yanıltabilir (".ts" macOS'a göre videodur); içeriğe bakılır.
    static func isText(_ start: Data, known: Bool) -> Bool {
        if start.starts(with: [0xFF, 0xFE]) || start.starts(with: [0xFE, 0xFF]) { return true }     // UTF-16
        if start.contains(0) { return false }
        // Son harf ortadan kesilmiş olabilir.
        return known || (0...3).contains { String(data: start.dropLast($0), encoding: .utf8) != nil }
    }

    /// İndirilen dosya sekmede mi, kendi uygulamasında mı açılsın? Arşiv, disk kalıbı ve uygulamalar kendi uygulamasında.
    static func opensInTab(_ url: URL) -> Bool {
        kind(url) != .preview || UTType(filenameExtension: url.pathExtension)?.conforms(to: .content) == true
    }

    static func load(_ url: URL, in webView: WKWebView) {
        if case .text(let mime) = kind(url), let data = try? Data(contentsOf: url) {
            // UTF-8 değilse eski Türkçe Windows dosyasıdır.
            let encoding = String(data: data, encoding: .utf8) == nil ? "windows-1254" : "utf-8"
            webView.load(data, mimeType: mime, characterEncodingName: encoding, baseURL: url)
        } else {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }
}

/// WebKit'in gösteremediği dosyanın Hızlı Bakış görünümü.
struct FilePreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        v.shouldCloseWithWindow = false     // sekme başka pencereye taşınabilir
        v.previewItem = url as NSURL
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) { v.close() }
}

/// Finder'dan bırakılan her dosyayı yeni sekmede açar.
struct FileDrop: ViewModifier {
    let browser: Browser
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2)
                        .background(.tint.opacity(0.12), in: .rect(cornerRadius: 8)).padding(2).allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                Task {
                    for p in providers { if let url = await Self.file(p) { browser.newTab(url: url) } }
                }
                return !providers.isEmpty
            }
    }

    private static func file(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url?.isFileURL == true ? url?.standardizedFileURL : nil) }
        }
    }
}
