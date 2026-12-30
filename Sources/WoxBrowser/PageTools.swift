import AppKit
import SwiftUI
import WebKit

/// Hem menü çubuğundaki Araçlar menüsü hem araç çubuğundaki düğme bunu gösterir.
struct PageToolsMenuItems: View {
    let browser: Browser?
    let manager: ProfileManager
    /// Menü çubuğundaki kopyada verilir: komut, basıldığı anda öndeki pencereye gider. Kısayollar da yalnızca orada tanımlanır.
    var front: (() -> Browser?)?
    private var hasShortcuts: Bool { front != nil }
    private var target: Browser? { front.map { $0() } ?? browser }

    var body: some View {
        let url = browser?.active.url
        @Bindable var settings = manager.settings
        Group {
            Button("Ekran Görüntüsü: Görünen Alan", systemImage: "camera.viewfinder") { target?.capture(.visible) }
            Button("Ekran Görüntüsü: Tam Sayfa", systemImage: "arrow.up.and.down.text.horizontal") { target?.capture(.fullPage) }
                .keyboardShortcut(hasShortcuts ? KeyboardShortcut("s", modifiers: [.command, .shift]) : nil)
            Button("Ekran Görüntüsü: Öğe Seç", systemImage: "cursorarrow.rays") { target?.capture(.element) }
                .keyboardShortcut(hasShortcuts ? KeyboardShortcut("s", modifiers: [.command, .option]) : nil)
            Button("Videoyu Pencere İçinde Pencere Yap", systemImage: "pip.enter") { target?.togglePictureInPicture() }
                .keyboardShortcut(hasShortcuts ? KeyboardShortcut("p", modifiers: [.command, .option]) : nil)
            Divider()
            Button("Renk Seç", systemImage: "eyedropper") { target?.pickColor() }
            Button("Yazı Tipi Bilgisi", systemImage: "textformat") { target?.showOverlay(.font) }
            Button("Cetvel", systemImage: "ruler") { target?.showOverlay(.ruler) }
            Button("Formu Örnek Bilgilerle Doldur", systemImage: "square.and.pencil") { target?.fillForm() }
        }
        .disabled(browser?.active.webView == nil)
        Button("Sayfanın QR Kodu…", systemImage: "qrcode") { target?.showQR() }.disabled(!["http", "https"].contains(url?.scheme?.lowercased()))
        Divider()
        if let site = SiteEnvironment.key(url) {
            Toggle("Kopyalamaya İzin Ver: \(site)", systemImage: "doc.on.doc", isOn: Binding { CopyUnlock.applies(to: url, settings.values) } set: { _ in target?.toggleCopyUnlock() })
                .disabled(settings.values.unlocksCopyEverywhere)
        }
        Toggle("Kopyalamaya Her Sitede İzin Ver", systemImage: "doc.on.doc.fill", isOn: $settings.values.unlocksCopyEverywhere)
        Divider()
        Toggle("Reklam ve İzleyicileri Engelle", systemImage: "shield.lefthalf.filled", isOn: Binding(
            get: { settings.values.blocksAds },
            set: { on in change { $0.blocksAds = on } }))
        if settings.values.blocksAds, let site = ContentBlocker.key(url) {
            let allowed = ContentBlocker.isAllowed(url, in: settings.values.adsAllowed)
            Button(allowed ? "\(site): Engellemeyi Aç" : "\(site): Engellemeyi Kapat", systemImage: (allowed ? "checkmark.shield" : "shield.slash")) {
                change { p in
                    if allowed {
                        p.adsAllowed = p.adsAllowed.filter { site != $0 && !site.hasSuffix("." + $0) }
                    } else {
                        p.adsAllowed.insert(site)
                    }
                }
            }
        }
        Divider()
        Toggle("Sayfaları Karart", systemImage: "moon", isOn: $settings.values.darkPages)
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("d", modifiers: [.command, .shift]) : nil)
        if settings.values.darkPages, let site = SiteEnvironment.key(url) {
            let isException = settings.values.darkExceptions.contains(site)
            Button(isException ? "\(site): Karart" : "\(site): Karartma", systemImage: (isException ? "moon" : "sun.max")) {
                if isException { settings.values.darkExceptions.remove(site) } else { settings.values.darkExceptions.insert(site) }
            }
        }
    }

    /// Engelleme kuralları ancak yeniden yüklenen sayfada görünür.
    private func change(_ edit: (inout Preferences) -> Void) {
        edit(&manager.settings.values)
        Task {
            await manager.blocker.refresh()
            if target?.active.isSleeping == false { target?.active.reload() }
        }
    }
}

/// Ayarlardaki "şu sitelerde kapalı" listesi.
struct SiteExceptions: View {
    let title: String
    @Binding var sites: Set<String>

    var body: some View {
        ForEach(sites.sorted(), id: \.self) { site in
            HStack {
                Text(site)
                Spacer()
                Text(title).foregroundStyle(.secondary)
                Button { sites.remove(site) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("\(site) sitesini listeden çıkar")
            }
        }
    }
}

enum PictureInPicture {
    static let isOn = "return [...document.querySelectorAll('video')].some(v => v.webkitPresentationMode === 'picture-in-picture')"
    static let toggle = """
        const all = [...document.querySelectorAll('video')], mode = 'picture-in-picture';
        const open = all.find(v => v.webkitPresentationMode === mode);
        if (open) { open.webkitSetPresentationMode('inline'); return true; }
        const area = v => { const r = v.getBoundingClientRect(); return r.width * r.height; };
        const video = all.filter(v => v.readyState > 0 && v.videoWidth).sort((a, b) => area(b) - area(a))[0];
        if (!video) return false;
        video.disablePictureInPicture = false;
        if (!video.webkitSupportsPresentationMode(mode)) return false;
        video.webkitSetPresentationMode(mode);
        return true;
        """
}

/// Araçların çalıştırılması; sonuçları `browser.toolResult` üzerinden gösterilir.
extension Browser {
    func capture(_ kind: Screenshot.Kind) {
        let tab = active
        guard let webView = tab.webView else { return }
        let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                                 timeZone: .current, calendar: .current))
        let name = "Ekran Görüntüsü \(tab.url?.host(percentEncoded: false) ?? "") \(stamp)"
        toolResult = nil
        run {
            if kind == .element {
                self.focusPage()
                guard let p = await PageOverlay.pick(in: webView) else { return }
                self.toolResult = .shots([Shot(name: name, image: try await Screenshot.element(p.rect, scroll: p.scroll, in: webView))])
            } else if tab.devices.isEmpty {
                let image = try await kind == .visible ? Screenshot.visible(webView) : Screenshot.fullPage(webView)
                self.toolResult = .shots([Shot(name: name, image: image)])
            } else {
                // Ekran boyutları açıkken hepsi, gerçek genişlikleriyle.
                var shots: [Shot] = []
                for d in tab.devices {
                    guard let w = tab.page(for: d)?.webView else { continue }
                    let image = try await kind == .visible ? Screenshot.visible(w, width: d.size.width) : Screenshot.fullPage(w, width: d.size.width)
                    shots.append(Shot(name: "\(name) \(d.name)", image: image))
                }
                self.toolResult = .shots(shots)
            }
        }
    }

    /// Sayfadaki en büyük videoyu küçük pencereye alır; zaten oradaysa sayfaya geri koyar.
    func togglePictureInPicture() {
        guard let webView = active.webView else { return }
        run {
            let found = try await webView.callAsyncJavaScript(PictureInPicture.toggle, contentWorld: PageWatch.world) as? Bool
            if found != true { self.message = "Bu sayfada açılabilecek bir video bulunamadı. Videoyu başlatıp yeniden dene." }
        }
    }

    func showQR() {
        guard let url = active.url, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        toolResult = .qr(url.absoluteString)
    }

    /// Bu sitede seçme ve kopyalama engelini kaldırır ya da geri bırakır.
    func toggleCopyUnlock() {
        guard let site = SiteEnvironment.key(active.url) else { return }
        if settings.values.copySites.remove(site) == nil { settings.values.copySites.insert(site) }
    }

    func pickColor() {
        toolResult = nil
        run {
            let sampler = NSColorSampler()
            if let color = await sampler.sample() { self.toolResult = .color(color) }
        }
    }

    func showOverlay(_ mode: PageOverlay.Mode) {
        guard let webView = active.webView else { return }
        toolResult = nil
        focusPage()
        run {
            guard let text = await PageOverlay.text(mode, in: webView) else { return }
            Self.copy(text)
            self.toolResult = .text(title: "Yazı tipi kopyalandı", detail: text)
        }
    }

    func fillForm() {
        guard let webView = active.webView else { return }
        run {
            let n = await FormFiller.fill(in: webView)
            self.toolResult = .text(title: n == 0 ? "Doldurulacak boş alan yok" : "\(n) alan dolduruldu",
                                    detail: n == 0 ? "" : "Bilgiler uydurma. Form gönderilmedi.")
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { self.message = error.localizedDescription } }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

enum ColorText {
    /// HEX, RGB ve HSL yazılışları (sRGB).
    static func all(_ color: NSColor) -> [String] {
        guard let c = color.usingColorSpace(.sRGB) else { return [] }
        let v = [c.redComponent, c.greenComponent, c.blueComponent].map { min(1, max(0, $0)) }
        let n = v.map { Int(($0 * 255).rounded()) }
        let high = v.max()!, low = v.min()!, delta = high - low, light = (high + low) / 2
        var hue = 0.0
        if delta > 0 {
            if high == v[0] { hue = (v[1] - v[2]) / delta + (v[1] < v[2] ? 6 : 0) }
            else if high == v[1] { hue = (v[2] - v[0]) / delta + 2 }
            else { hue = (v[0] - v[1]) / delta + 4 }
        }
        let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * light - 1))
        return [
            String(format: "#%02X%02X%02X", n[0], n[1], n[2]),
            "rgb(\(n[0]), \(n[1]), \(n[2]))",
            "hsl(\(Int((hue * 60).rounded()) % 360), \(Int((saturation * 100).rounded()))%, \(Int((light * 100).rounded()))%)",
        ]
    }
}

/// Sayfanın sağ altında araç sonucu: görüntü önizlemesi, renk veya kısa bilgi.
struct ToolResultView: View {
    let browser: Browser
    let result: ToolResult
    @State private var saved: [URL] = []
    @State private var copied = ""

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            switch result {
            case .shots(let shots): shotsView(shots)
            case .color(let color): colorView(color)
            case .qr(let link): QRPanel(browser: browser, link: link).id(link)
            case .text(let title, let detail):
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.semibold)
                    if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(6) }
                }
                .frame(maxWidth: 300, alignment: .leading)
            }
            IconButton("xmark", "Kapat") { browser.toolResult = nil }
        }
        .font(.system(size: 13))
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
        .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
        .padding(16)
    }

    private func shotsView(_ shots: [Shot]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(shots) { s in
                    VStack(spacing: 4) {
                        Image(nsImage: s.image).resizable().scaledToFill()
                            .frame(width: shots.count > 2 ? 80 : 150, height: 110, alignment: .top)
                            .clipShape(.rect(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
                        Text(verbatim: "\(Int(s.image.size.width))×\(Int(s.image.size.height))").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button(copied.isEmpty ? "Kopyala" : "Kopyalandı") {
                    NSPasteboard.general.clearContents()
                    let items = shots.compactMap { s in Screenshot.png(s.image).map { data in
                        let item = NSPasteboardItem(); item.setData(data, forType: .png); return item
                    } }
                    if NSPasteboard.general.writeObjects(items) { copied = "resim" }
                }
                if saved.isEmpty {
                    Button("Kaydet") {
                        do { saved = try Screenshot.save(shots, in: DownloadStore.folder(browser.settings)) }
                        catch { browser.message = "Kaydedilemedi: \(error.localizedDescription)" }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Finder'da Göster") { NSWorkspace.shared.activateFileViewerSelecting(saved) }
                }
            }
            .fixedSize()
        }
    }

    private func colorView(_ color: NSColor) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: color)).frame(width: 56, height: 56)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ColorText.all(color), id: \.self) { text in
                    Button { Browser.copy(text); copied = text } label: {
                        HStack(spacing: 6) {
                            Text(text).font(.system(size: 12, design: .monospaced))
                            Image(systemName: copied == text ? "checkmark" : "doc.on.doc").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).help("Kopyala")
                }
            }
        }
    }
}
