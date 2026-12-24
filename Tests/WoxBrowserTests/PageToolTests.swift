import AppKit
import WebKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct PageToolTests {
    private func open(_ html: String, dark: Bool = false) async throws -> (Browser, WKWebView) {
        let settings = AppSettings(); settings.values.darkPages = dark
        let b = Browser(settings: settings)
        b.active.load(try Site(["a.html": "<title>hazir</title>" + html])["a.html"])
        let w = b.active.webView!
        w.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        try await eventually("sayfa") { b.active.title == "hazir" && !b.active.isLoading }
        return (b, w)
    }

    private func isRed(_ c: NSColor) -> Bool { c.redComponent > 0.6 && c.greenComponent < 0.35 }

    @Test func screenshots() async throws {
        let (_, w) = try await open("<body style='margin:0'><div style='position:fixed;top:0;height:40px;width:100%;background:lime'></div><div style='height:2900px'></div><div id=alt style='height:100px;background:red'></div>")
        #expect(try await Screenshot.visible(w).size == NSSize(width: 600, height: 400))
        let full = try await Screenshot.fullPage(w)
        #expect(full.size == NSSize(width: 600, height: 3000))
        #expect(isRed(color(full, 0.5, 0.99)) && color(full, 0.5, 0.005).greenComponent > 0.8)
        #expect(color(full, 0.5, 0.5).blueComponent > 0.95)
        #expect(try await Screenshot.fullPage(w, width: 1200).size == NSSize(width: 1200, height: 6000))
        // Ekranın altındaki öğe tam sayfadan kesilir
        let below = try await Screenshot.element(CGRect(x: 0, y: 2900, width: 600, height: 100), scroll: .zero, in: w)
        #expect(below.size == NSSize(width: 600, height: 100) && isRed(color(below, 0.5, 0.1)) && isRed(color(below, 0.5, 0.95)))
        let bar = try await Screenshot.element(CGRect(x: 10, y: 5, width: 100, height: 20), scroll: .zero, in: w)
        #expect(bar.size == NSSize(width: 100, height: 20) && color(bar, 0.5, 0.5).greenComponent > 0.8)
        // Yakınlaştırılmış sayfada da doğru yer kesilmeli
        w.pageZoom = 1.5
        try await Task.sleep(for: .milliseconds(200))
        let r = try await w.evaluateJavaScript("(()=>{const r=alt.getBoundingClientRect();return [r.left,r.top,r.width,r.height]})()") as! [Double]
        let zoomed = try await Screenshot.element(CGRect(x: r[0], y: r[1], width: r[2], height: r[3]), scroll: .zero, in: w)
        #expect(isRed(color(zoomed, 0.5, 0.1)) && isRed(color(zoomed, 0.5, 0.9)), "\(zoomed.size)")

        let folder = try Site([:]).root
        let shot = Shot(name: "a/b", image: bar)
        let files = try Screenshot.save([shot, shot], in: folder)
        #expect(files.map(\.lastPathComponent) == ["a_b.png", "a_b 2.png"] && NSImage(contentsOf: files[1])?.size == bar.size)
    }

    @Test func fullPageInDarkMode() async throws {
        let (_, w) = try await open("<body style='margin:0'><div style='height:2000px'></div>", dark: true)
        try await eventually("karardı") { color(try await Screenshot.visible(w), 0.5, 0.5).redComponent < 0.2 }
        #expect(color(try await Screenshot.fullPage(w), 0.5, 0.9).redComponent < 0.2)
    }

    /// Bazı macOS sürümlerinde PDF'te sayfanın zemini yok.
    @Test func emptyPDFUsesPageColor() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let c = try #require(CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: &box, nil) })
        c.beginPDFPage(nil); c.endPDFPage(); c.closePDF()
        #expect(color(try Screenshot.render(data as Data, background: .black), 0.5, 0.9).redComponent < 0.1)
        #expect(color(try Screenshot.render(data as Data), 0.5, 0.9).redComponent > 0.9)
    }

    @Test func overlayTools() async throws {
        let (_, w) = try await open("<body style='margin:0'><button id=d onclick='window.basildi=1' style='position:absolute;left:50px;top:60px;width:200px;height:40px;font:italic 700 18px/24px Georgia;color:#ff0000;letter-spacing:1px'>x</button><div style='position:absolute;left:400px;top:60px;width:100px;height:40px'></div>")
        let click = "document.getElementById('wox-overlay').dispatchEvent(new MouseEvent('click',{clientX:100,clientY:80,bubbles:true}))"
        func ready() async throws { try await eventually("katman") { try await w.evaluateJavaScript("!!document.getElementById('wox-overlay')") as? Bool == true } }
        async let pick = PageOverlay.pick(in: w)
        try await ready(); _ = try await w.evaluateJavaScript(click)
        #expect(await pick?.rect == CGRect(x: 50, y: 60, width: 200, height: 40))
        async let font = PageOverlay.text(.font, in: w)
        try await ready(); _ = try await w.evaluateJavaScript(click)
        let text = await font ?? ""
        for part in ["Georgia", "18px", "24px", "700", "italic", "1px", "#FF0000"] { #expect(text.contains(part), "\(text)") }
        async let ruler = PageOverlay.text(.ruler, in: w)
        try await ready(); _ = try await w.evaluateJavaScript(click)
        // Sabitlenen düğme (sağ kenarı 250) ile kutu (sol kenarı 400) arasında kırmızı mesafe etiketi
        let before = color(try await Screenshot.visible(w), 280.0 / 600, 80.25 / 400)
        #expect(before.greenComponent > 0.95)
        _ = try await w.evaluateJavaScript(click.replacingOccurrences(of: "'click',{clientX:100", with: "'mousemove',{clientX:450"))
        try await eventually("mesafe") {
            let c = color(try await Screenshot.visible(w), 280.0 / 600, 80.25 / 400)
            return c.redComponent > 0.8 && c.greenComponent < 0.5
        }
        _ = try await w.evaluateJavaScript("dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}))")
        #expect(await ruler == nil)
        // Araçlar sayfaya tıklamamalı ve arkada iz bırakmamalı
        #expect(try await w.evaluateJavaScript("(window.basildi ?? 0) + document.querySelectorAll('#wox-overlay').length") as? Int == 0)
    }

    @Test func formFilling() async throws {
        let (_, w) = try await open("""
            <form onsubmit='window.gitti=1'><label>Ad <input name=firstName></label><label>Soyadınız <input name=a1></label><input name=soyad placeholder=Soyad><input name=adSoyad><input type=email name=e>
            <input name=telefon maxlength=5><input type=password name=p><input type=number name=yas min=18 max=25><input type=date name=dogumTarihi>
            <input name=dolu value=kalsin><input name=kapali disabled><input name=gizli style='display:none'><input name=cardNumber autocomplete=cc-number><input type=file name=f>
            <select name=s><option value=''>Seç</option><option value=1>Bir</option></select><input type=radio name=r value=1><input type=radio name=r value=2>
            <input type=checkbox name=kosul required><input type=checkbox name=bulten><textarea name=mesaj></textarea></form>
            <script>window.olay=0;addEventListener('input',()=>olay++)</script>
            """)
        #expect(await FormFiller.fill(in: w) == 13)
        let v = try await w.evaluateJavaScript("Object.fromEntries([...document.querySelectorAll('input,select,textarea')].filter(e=>e.type!='radio'&&e.type!='file').map(e=>[e.name,e.type=='checkbox'?String(e.checked):e.value]))") as? [String: String] ?? [:]
        #expect(["Ayşe", "Mehmet", "Zeynep", "Emre", "Elif", "Can"].contains(v["firstName"]))
        #expect(["Yılmaz", "Kaya", "Demir", "Çelik", "Şahin"].contains(v["a1"]) && v["adSoyad"]?.contains(" ") == true)
        #expect(v["soyad"] == v["a1"])
        #expect(v["e"]?.hasSuffix("@example.com") == true && v["telefon"]?.count == 5 && v["yas"] == "25" && v["dogumTarihi"] == "1990-05-15")
        #expect(v["dolu"] == "kalsin" && v["kapali"] == "" && v["gizli"] == "" && v["cardNumber"] == "")
        #expect(v["s"] == "1" && v["kosul"] == "true" && v["bulten"] == "false" && v["mesaj"]?.isEmpty == false && v["p"]?.isEmpty == false)
        #expect(try await w.evaluateJavaScript("document.querySelectorAll('[type=radio]:checked').length*100 + (olay > 8 ? 1 : 0) + (window.gitti ?? 0)*1000") as? Int == 101)
        #expect(await FormFiller.fill(in: w) == 0)
    }

    /// Adres çubuğu odaktayken başlangıç sayfasından açılan adres de görünmeli.
    @Test func addressFollowsPage() async throws {
        let b = Browser(); let win = host(b); defer { win.close() }
        let field = try #require(find(AddressField.Field.self, in: win.contentView))
        field.focusAndSelectAll()
        let site = try Site(["a.html": "<title>A</title>"])
        b.open(bookmark: site["a.html"])
        try await eventually("adres") { field.stringValue.hasSuffix("a.html") }
    }

    @Test func colorText() {
        #expect(ColorText.all(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) == ["#FF0000", "rgb(255, 0, 0)", "hsl(0, 100%, 50%)"])
        #expect(ColorText.all(NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)) == ["#336699", "rgb(51, 102, 153)", "hsl(210, 50%, 40%)"])
        #expect(ColorText.all(.white).last == "hsl(0, 0%, 100%)")
    }
}
