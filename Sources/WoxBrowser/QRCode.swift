import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Bir bağlantının QR kodu; PNG ve SVG olarak çizilir.
struct QRCode {
    enum Shape: String, CaseIterable, Identifiable {
        case square = "Kare", rounded = "Yuvarlak", dots = "Nokta"
        var id: Self { self }
    }

    var text: String
    var color = "#101014"
    var shape = Shape.rounded
    var isTransparent = false
    /// Ortaya konan site simgesi.
    var logo: NSImage?

    /// Kodun çevresinde bırakılması gereken boşluk (hücre).
    static let margin = 4

    /// Koyu hücreler; metin sığmıyorsa nil.
    func cells() -> [[Bool]]? {
        guard !text.isEmpty else { return nil }
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = logo == nil ? "M" : "H"      // simgenin örttüğü yer hata payından karşılanır
        guard let image = f.outputImage else { return nil }
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        CIContext().render(image, toBitmap: &pixels, rowBytes: w * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let all = (0..<h).map { y in (0..<w).map { pixels[(y * w + $0) * 4] < 128 } }
        guard let top = all.firstIndex(where: { $0.contains(true) }), let left = all[top].firstIndex(of: true) else { return nil }
        let n = w - 2 * left
        return n >= 21 ? (0..<n).map { y in (0..<n).map { all[top + y][left + $0] } } : nil
    }

    /// Hücre biriminde, sol üstten başlayan çizim (kenar boşluğu dahil).
    static func path(_ cells: [[Bool]], shape: Shape) -> CGPath {
        let n = cells.count, m = CGFloat(margin), p = CGMutablePath()
        func add(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ radius: CGFloat) {
            let r = CGRect(x: x + m, y: y + m, width: size, height: size)
            if radius == 0 { p.addRect(r) } else { p.addRoundedRect(in: r, cornerWidth: radius, cornerHeight: radius) }
        }
        let k: CGFloat = shape == .square ? 0 : 1
        let eyes = [(0, 0), (n - 7, 0), (0, n - 7)]
        for (x, y) in eyes {
            let x = CGFloat(x), y = CGFloat(y)
            add(x, y, 7, 2 * k); add(x + 1, y + 1, 5, 1.3 * k); add(x + 2, y + 2, 3, 0.9 * k)
        }
        for y in 0..<n {
            for x in 0..<n where cells[y][x] && !eyes.contains(where: { x >= $0.0 && x < $0.0 + 7 && y >= $0.1 && y < $0.1 + 7 }) {
                switch shape {
                case .square: add(CGFloat(x), CGFloat(y), 1, 0)
                case .rounded: add(CGFloat(x) + 0.03, CGFloat(y) + 0.03, 0.94, 0.3)
                case .dots: add(CGFloat(x) + 0.05, CGFloat(y) + 0.05, 0.9, 0.45)
                }
            }
        }
        return p
    }

    private func logoFrame(_ side: CGFloat) -> CGRect { CGRect(x: side * 0.4, y: side * 0.4, width: side * 0.2, height: side * 0.2) }

    /// En az `minimum` piksel genişlikte resim.
    func image(minimum: Int = 1024) -> NSImage? {
        guard let cells = cells() else { return nil }
        let side = cells.count + 2 * Self.margin, scale = Int((Double(minimum) / Double(side)).rounded(.up)), size = side * scale
        guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if !isTransparent { c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: size, height: size)) }
        c.saveGState()
        c.translateBy(x: 0, y: CGFloat(size)); c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        c.addPath(Self.path(cells, shape: shape))
        c.setFillColor(NSColor(Color(hex: color) ?? .black).cgColor)
        c.fillPath(using: .evenOdd)
        c.restoreGState()
        if let logo, let cg = logo.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let r = logoFrame(CGFloat(size))
            c.setFillColor(.white)
            c.addPath(CGPath(roundedRect: r, cornerWidth: r.width * 0.22, cornerHeight: r.width * 0.22, transform: nil)); c.fillPath()
            c.interpolationQuality = .high
            c.draw(cg, in: r.insetBy(dx: r.width * 0.14, dy: r.width * 0.14))
        }
        return c.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: size, height: size)) }
    }

    func svg() -> String? {
        guard let cells = cells() else { return nil }
        let side = CGFloat(cells.count + 2 * Self.margin)
        func t(_ v: CGFloat) -> String { String(format: "%g", (Double(v) * 1000).rounded() / 1000) }
        var d = ""
        Self.path(cells, shape: shape).applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: d += "M\(t(p[0].x)) \(t(p[0].y))"
            case .addLineToPoint: d += "L\(t(p[0].x)) \(t(p[0].y))"
            case .addQuadCurveToPoint: d += "Q\(t(p[0].x)) \(t(p[0].y)) \(t(p[1].x)) \(t(p[1].y))"
            case .addCurveToPoint: d += "C\(t(p[0].x)) \(t(p[0].y)) \(t(p[1].x)) \(t(p[1].y)) \(t(p[2].x)) \(t(p[2].y))"
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        var body = isTransparent ? "" : "<rect width=\"\(t(side))\" height=\"\(t(side))\" fill=\"#fff\"/>"
        body += "<path fill=\"\(color)\" fill-rule=\"evenodd\" d=\"\(d)\"/>"
        if let logo, let png = Screenshot.png(logo) {
            let r = logoFrame(side), i = r.insetBy(dx: r.width * 0.14, dy: r.width * 0.14)
            body += "<rect x=\"\(t(r.minX))\" y=\"\(t(r.minY))\" width=\"\(t(r.width))\" height=\"\(t(r.height))\" rx=\"\(t(r.width * 0.22))\" fill=\"#fff\"/>"
            body += "<image x=\"\(t(i.minX))\" y=\"\(t(i.minY))\" width=\"\(t(i.width))\" height=\"\(t(i.height))\" href=\"data:image/png;base64,\(png.base64EncodedString())\"/>"
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(t(side)) \(t(side))\" width=\"1024\" height=\"1024\">\(body)</svg>"
    }

    /// Beyaz üzerinde telefonların rahat okuyacağı kadar koyu mu?
    static func isReadable(_ hex: String) -> Bool {
        guard let c = Color(hex: hex).flatMap({ NSColor($0).usingColorSpace(.sRGB) }) else { return false }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        return 1.05 / (l + 0.05) >= 3
    }
}

/// Sağ altta açılan QR kod kutusu: bağlantı, renk, biçim ve indirme.
struct QRPanel: View {
    let browser: Browser
    @State private var code: QRCode
    @State private var hasLogo = false
    @State private var saved: URL?
    @State private var copied = false
    private let icon: NSImage?
    private let host: String

    static let colors = ["#101014", "#1D4ED8", "#6D28D9", "#BE185D", "#C2410C", "#15803D"]

    init(browser: Browser, link: String) {
        self.browser = browser
        _code = State(initialValue: QRCode(text: link))
        icon = browser.favicons.image(for: URL(string: link))
        host = URL(string: link)?.host(percentEncoded: false) ?? "baglanti"
    }

    private var current: QRCode {
        var c = code
        c.logo = hasLogo ? icon : nil
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("QR Kod").font(.system(size: 15, weight: .semibold))
            Group {
                if let image = current.image(minimum: 520) {
                    Image(nsImage: image).resizable().interpolation(.high).background(code.isTransparent ? Color.white.opacity(0.85) : .clear)
                } else {
                    Text(code.text.isEmpty ? "Bağlantı yaz" : "Bu bağlantı QR kod için çok uzun").foregroundStyle(.secondary)
                }
            }
            .frame(width: 260, height: 260)
            .clipShape(.rect(cornerRadius: 12))
            TextField("Bağlantı", text: $code.text).textFieldStyle(.roundedBorder)
            Picker("Biçim", selection: $code.shape) { ForEach(QRCode.Shape.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 8) {
                ForEach(Self.colors, id: \.self) { hex in
                    Button { code.color = hex } label: {
                        Circle().fill(Color(hex: hex)!).frame(width: 22, height: 22)
                            .overlay { Circle().strokeBorder(.white.opacity(0.35)) }
                            .padding(3).overlay { if code.color == hex { Circle().strokeBorder(.tint, lineWidth: 2) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel("Renk \(hex)")
                }
                ColorPicker("Başka renk", selection: Binding { Color(hex: code.color) ?? .black } set: { code.color = $0.hex }, supportsOpacity: false)
                    .labelsHidden().help("Başka renk")
            }
            if !QRCode.isReadable(code.color) { Text("Bu renk çok açık, telefonlar okuyamayabilir.").font(.system(size: 11)).foregroundStyle(.orange) }
            Toggle("Zemini şeffaf yap", isOn: $code.isTransparent)
            if icon != nil { Toggle("Ortaya site simgesini koy", isOn: $hasLogo) }
            HStack {
                Button("PNG İndir") { save("png") { current.image().flatMap(Screenshot.png) } }.buttonStyle(.borderedProminent)
                Button("SVG İndir") { save("svg") { current.svg().map { Data($0.utf8) } } }
                Button(copied ? "Kopyalandı" : "Kopyala") {
                    guard let data = current.image().flatMap(Screenshot.png) else { return }
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setData(data, forType: .png)
                }
            }
            .disabled(current.text.isEmpty)
            if let saved {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(saved.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Button("Göster") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }.buttonStyle(.link)
                }
                .font(.system(size: 12))
            }
        }
        .toggleStyle(.checkbox)
        .frame(width: 260)
        .onChange(of: "\(code.text)|\(code.color)|\(code.shape)|\(code.isTransparent)|\(hasLogo)") { saved = nil; copied = false }
    }

    private func save(_ type: String, _ data: () -> Data?) {
        guard let data = data() else { return browser.message = "QR kod oluşturulamadı; bağlantı çok uzun olabilir." }
        do { saved = try Self.write(data, name: "QR \(host).\(type)", in: DownloadStore.folder(browser.settings)) }
        catch { browser.message = "Kaydedilemedi: \(error.localizedDescription)" }
    }

    static func write(_ data: Data, name: String, in folder: URL) throws -> URL {
        let url = DownloadStore.freeURL(for: DownloadStore.safeName(name), in: folder)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
}
