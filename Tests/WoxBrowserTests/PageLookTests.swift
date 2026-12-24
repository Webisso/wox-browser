import AppKit
import WebKit
import Testing
@testable import WoxBrowser

/// Görüntünün oranla verilen noktasındaki rengin parlaklığı (0 siyah, 1 beyaz).
func color(_ image: NSImage, _ x: Double, _ y: Double) -> NSColor {
    let r = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
    return r.colorAt(x: Int(x * Double(r.pixelsWide)), y: Int(y * Double(r.pixelsHigh)))!
}

@Suite(.timeLimit(.minutes(1))) struct PageLookTests {
    @Test func adBlocking() async throws {
        let site = try Site(["a.html": "<title>A</title><ins class=adsbygoogle>r</ins><p id=p>y</p><script src='http://localhost:18754/r.js'></script>",
                             "r.js": ""])
        try Data("window.reklam=1".utf8).write(to: site["r.js"])
        let s = try await Server(18754, site)
        let settings = AppSettings()
        let blocker = ContentBlocker(settings: settings, domains: ContentBlocker.domains + ["localhost"])
        let b = Browser(settings: settings); let t = b.active
        blocker.attach(b.configuration.userContentController)
        await blocker.refresh()
        let js = { (code: String) in try await t.webView!.evaluateJavaScript(code) }
        let ad = "document.querySelector('ins') ? getComputedStyle(document.querySelector('ins')).display + (window.reklam ?? 0) : ''"
        t.load(s["/a.html"])
        try await eventually("engellendi") { let shown = try await js(ad) as? String; return t.title == "A" && !t.isLoading && shown == "none0" }
        #expect(try await js("getComputedStyle(p).display") as? String == "block")
        // Yalnızca bu sitede kapat
        settings.values.adsAllowed = ["127.0.0.1"]
        await blocker.refresh(); t.reload()
        try await eventually("izin verildi") { try await js(ad) as? String == "inline1" }
        // Tamamen kapat, yeniden aç
        settings.values.adsAllowed = []; settings.values.blocksAds = false
        await blocker.refresh(); t.reload()
        try await eventually("kapalı") { try await js(ad) as? String == "inline1" }
        settings.values.blocksAds = true
        await blocker.refresh(); t.reload()
        try await eventually("yeniden açık") { try await js(ad) as? String == "none0" }
        #expect(ContentBlocker.isAllowed(URL(string: "https://www.a.ornek.com/x"), in: ["ornek.com"]))
        #expect(!ContentBlocker.isAllowed(URL(string: "https://xornek.com"), in: ["ornek.com"]))
    }

    @Test func darkPages() async throws {
        let red = "<img style='position:fixed;left:0;top:0;width:50%;height:20%' src=\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='10' height='10'><rect width='10' height='10' fill='red'/></svg>\">"
        let site = try Site([
            "acik.html": "<title>acik</title>\(red)",
            "koyu.html": "<title>koyu</title><body style='background:#111'>\(red)",
            "kendi.html": "<title>kendi</title><style>body{background:#fff}@media(prefers-color-scheme:dark){body{background:#003}}</style>",
            "kutu.html": "<title>kutu</title><div style='position:fixed;inset:0;background:#111'></div>",
        ])
        let s = try await Server(18755, site)
        let settings = AppSettings(); settings.values.darkPages = true
        let b = Browser(settings: settings); let t = b.active
        func open(_ name: String) async throws {
            t.load(s["/\(name).html"]); t.webView!.frame = NSRect(x: 0, y: 0, width: 400, height: 400)
            try await eventually("yüklendi") { t.title == name && !t.isLoading }
        }
        func brightness(_ x: Double = 0.5, _ y: Double = 0.5) async throws -> Double {
            Double(color(try await t.webView!.takeSnapshot(configuration: nil), x, y).usingColorSpace(.deviceRGB)!.brightnessComponent)
        }
        try await open("acik")
        try await eventually("karardı") { try await brightness() < 0.2 }
        let image = color(try await t.webView!.takeSnapshot(configuration: nil), 0.2, 0.1)
        // İki kez çevrilen çok doygun renkler biraz solar; ton aynı kalmalı.
        #expect(image.redComponent > 0.6 && image.greenComponent < 0.35 && image.blueComponent < 0.35, "resim rengi korunmalı: \(image)")
        for name in ["koyu", "kutu"] {
            try await open(name)
            try await eventually("\(name) çevrilmedi") { try await brightness() < 0.2 }
        }
        try await open("kendi")
        try await eventually("sitenin kendi koyu rengi") {
            let c = color(try await t.webView!.takeSnapshot(configuration: nil), 0.5, 0.5)
            return c.blueComponent > 0.1 && c.redComponent < 0.1
        }
        // Açık sayfada anında kapanıp açılmalı
        try await open("acik")
        settings.values.darkExceptions = ["127.0.0.1:18755"]; b.darkPagesChanged()
        try await eventually("istisna") { try await brightness() > 0.9 }
        t.reload()
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await brightness() > 0.9)
        settings.values.darkExceptions = []; b.darkPagesChanged()
        try await eventually("yeniden karardı") { try await brightness() < 0.2 }
        settings.values.darkPages = false; b.darkPagesChanged()
        try await eventually("kapandı") { try await brightness() > 0.9 }
    }
}
