import AppKit
import PDFKit
import WebKit

/// Bir sayfanın görüntüsünü alır. Bütün ölçüler CSS pikselidir.
enum Screenshot {
    enum Kind { case visible, fullPage, element }

    enum Failure: LocalizedError {
        case failed, tooLarge
        var errorDescription: String? {
            switch self {
            case .failed: "Ekran görüntüsü alınamadı."
            case .tooLarge: "Sayfa tek bir görüntü için çok uzun."
            }
        }
    }

    /// `width`: küçültülmüş ekran boyutu görünümünde cihazın gerçek genişliği.
    static func visible(_ webView: WKWebView, width: CGFloat? = nil) async throws -> NSImage {
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = width.map { NSNumber(value: Double($0)) }
        return try await webView.takeSnapshot(configuration: c)
    }

    /// WebKit ekrana sığmayan kısmı görüntüye koymuyor; sayfanın tamamını PDF olarak alıp resme çeviriyoruz.
    static func fullPage(_ webView: WKWebView, width: CGFloat? = nil) async throws -> NSImage {
        try await loadLazyImages(webView)
        let data = try await webView.pdf(configuration: WKPDFConfiguration())
        // Bazı macOS sürümleri sayfanın zeminini PDF'e koymuyor; boş kalan yer sayfanın kendi rengiyle dolar.
        return try render(data, width: width, background: webView.underPageBackgroundColor)
    }

    /// `rect`: sayfanın görünen kısmına göre öğenin yeri. Ekrana sığmayan öğe tam sayfadan kesilir.
    static func element(_ rect: CGRect, scroll: CGPoint, in webView: WKWebView) async throws -> NSImage {
        let zoom = webView.pageZoom * webView.magnification
        let inView = CGRect(x: rect.minX * zoom, y: rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
        if webView.bounds.insetBy(dx: -1, dy: -1).contains(inView) {
            let c = WKSnapshotConfiguration()
            c.rect = inView
            return try await webView.takeSnapshot(configuration: c)
        }
        let page = try await fullPage(webView)
        guard let whole = page.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Failure.failed }
        let scale = CGFloat(whole.width) / page.size.width
        let crop = inView.offsetBy(dx: scroll.x * zoom, dy: scroll.y * zoom)
        let pixels = CGRect(x: crop.minX * scale, y: crop.minY * scale, width: crop.width * scale, height: crop.height * scale)
        guard let cut = whole.cropping(to: pixels.integral) else { throw Failure.failed }
        return NSImage(cgImage: cut, size: NSSize(width: CGFloat(cut.width) / scale, height: CGFloat(cut.height) / scale))
    }

    /// Kaydırınca yüklenen resimler de görüntüde olsun; en fazla birkaç saniye beklenir.
    private static func loadLazyImages(_ webView: WKWebView) async throws {
        _ = try await webView.callAsyncJavaScript("""
            const lazy = [...document.querySelectorAll('img[loading="lazy"]')];
            lazy.forEach(i => i.loading = 'eager');
            const waiting = [...document.images].filter(i => !i.complete).map(i => new Promise(r => { i.onload = i.onerror = r; }));
            await Promise.race([Promise.all(waiting), new Promise(r => setTimeout(r, 4000))]);
            """, contentWorld: PageWatch.world)
    }

    static func render(_ pdf: Data, width wanted: CGFloat? = nil, background: NSColor = .white) throws -> NSImage {
        guard let doc = PDFDocument(data: pdf), doc.pageCount > 0 else { throw Failure.failed }
        // Çok uzun sayfalar birden fazla PDF sayfasına bölünebilir; alt alta birleştirilir.
        let pages = (0..<doc.pageCount).compactMap(doc.page(at:))
        let sizes = pages.map { $0.bounds(for: .mediaBox).size }
        let width = sizes.map(\.width).max() ?? 0, height = sizes.reduce(0) { $0 + $1.height }
        // Retina netliği; dev sayfalarda bellek taşmasın diye düşürülür.
        let limit: CGFloat = 150_000_000
        let grow = (wanted ?? width) / max(width, 1)
        let scale = min(2 * grow, sqrt(limit / max(width * height, 1)))
        guard width >= 1, height >= 1, scale >= 0.5 else { throw width < 1 || height < 1 ? Failure.failed : Failure.tooLarge }
        guard let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.tooLarge }
        context.setFillColor(.white)
        let all = CGRect(x: 0, y: 0, width: context.width, height: context.height)
        context.fill(all)
        if let color = background.usingColorSpace(.sRGB) {
            context.setFillColor(color.cgColor)
            context.fill(all)
        }
        context.scaleBy(x: scale, y: scale)
        var top = height
        for (page, size) in zip(pages, sizes) {
            top -= size.height
            context.saveGState()
            context.translateBy(x: 0, y: top)
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
        }
        guard let image = context.makeImage() else { throw Failure.failed }
        return NSImage(cgImage: image, size: NSSize(width: width * grow, height: height * grow))
    }

    // MARK: Çıktı

    static func png(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size       // Retina görüntü iki kat büyük açılmasın
        return rep.representation(using: .png, properties: [:])
    }

    static func save(_ shots: [Shot], in folder: URL) throws -> [URL] {
        try shots.map { shot in
            guard let data = png(shot.image) else { throw Failure.failed }
            let url = DownloadStore.freeURL(for: DownloadStore.safeName(shot.name + ".png"), in: folder)
            try data.write(to: url, options: .withoutOverwriting)
            return url
        }
    }
}

struct Shot: Identifiable {
    let id = UUID()
    let name: String
    let image: NSImage
}

/// Bir aracın sağ altta gösterdiği sonuç.
enum ToolResult {
    case shots([Shot])
    case color(NSColor)
    case qr(String)
    case text(title: String, detail: String)
}
