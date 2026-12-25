import AppKit
import Observation
import SwiftUI

/// Ziyaret edilen sitelerin ikonları. Her profilin kendi klasörü vardır.
@Observable
final class FaviconStore {
    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private let folder: URL?
    // Çerez taşımayan, diske bir şey yazmayan bağlantı.
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)

    init(folder: URL? = nil) {
        self.folder = folder
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "png" {
            images[f.deletingPathExtension().lastPathComponent] = NSImage(contentsOf: f)
        }
    }

    func image(for url: URL?) -> NSImage? { url?.host().flatMap { images[$0] } }

    /// Sayfanın bildirdiği ikonu (yoksa /favicon.ico) uygulama açıkken site başına bir kez indirir.
    func fetch(_ icon: URL?, for page: URL) async {
        guard ["http", "https"].contains(page.scheme?.lowercased()), let host = page.host(),
              requested.insert(host).inserted else { return }
        let candidates = [icon, URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL].compactMap(\.self)
        for url in candidates where ["http", "https", "data"].contains(url.scheme?.lowercased()) {
            guard let (data, response) = try? await session.data(from: url), data.count < 2_000_000,
                  (response as? HTTPURLResponse)?.statusCode ?? 200 == 200,
                  let png = Self.thumbnail(data) else { continue }
            keep(png, for: host)
            return
        }
    }

    /// İçe aktarılan ikonlar; site ziyaret edilince yenisi gelir.
    func add(_ icons: [String: Data]) {
        for (host, data) in icons where images[host] == nil {
            if let png = Self.thumbnail(data) { keep(png, for: host) }
        }
    }

    private func keep(_ png: Data, for host: String) {
        images[host] = NSImage(data: png)
        guard let folder, !host.contains("/") else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? png.write(to: folder.appending(path: host + ".png"), options: .atomic)
    }

    /// 64×64 piksel PNG'ye küçültür.
    static func thumbnail(_ data: Data) -> Data? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let scale = 64 / max(image.size.width, image.size.height)
        let w = image.size.width * scale, h = image.size.height * scale
        image.draw(in: NSRect(x: (64 - w) / 2, y: (64 - h) / 2, width: w, height: h))
        return rep.representation(using: .png, properties: [:])
    }
}

/// Site ikonu; henüz bilinmiyorsa sitenin baş harfi.
struct SiteIcon: View {
    let url: URL?
    let title: String
    var size: CGFloat = 16
    @Environment(Browser.self) private var browser

    var body: some View {
        if let page = InternalPage(url) {
            Image(systemName: page.symbol).font(.system(size: size * 0.85)).foregroundStyle(.tint).frame(width: size, height: size)
        } else if let image = browser.favicons.image(for: url) {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.2))
        } else {
            let host = url?.host(percentEncoded: false) ?? title
            let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            // Aynı site her açılışta aynı rengi alsın diye kendi toplamımız (hashValue değişkendir).
            let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
            let color = FolderColor.allCases[sum % FolderColor.allCases.count].color
            Text(name.prefix(1).uppercased())
                .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(color.mix(with: .black, by: 0.25), in: .rect(cornerRadius: size * 0.25))
        }
    }
}
