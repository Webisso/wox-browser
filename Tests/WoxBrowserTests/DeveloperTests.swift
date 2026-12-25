import AppKit
import WebKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct DeveloperTests {
    @Test func findInPage() async throws {
        let site = try Site(["a.html": "<title>A</title><p>elma armut</p><p>elma kiraz</p>"])
        let b = Browser(); let w = host(b); defer { w.close() }
        b.active.load(site["a.html"])
        try await eventually("yüklendi") { b.active.title == "A" && !b.active.isLoading }
        let page = b.active.webView!
        b.startFind()
        b.findText = "elma"
        b.find(forward: true, restart: true)
        try await eventually("seçildi") { try await page.evaluateJavaScript("getSelection().toString()") as? String == "elma" }
        #expect(!b.findFailed)
        b.findText = "muz"
        b.find(forward: true, restart: true)
        try await eventually("bulunamadı") { b.findFailed }
        b.newTab()
        #expect(!b.isFinding)
    }

    @Test func zoomIsPerSiteAndPersists() async throws {
        let dir = try Site([:])
        let file = JSONFile<[String: Double]>(url: dir["z.json"])
        let b = Browser(zooms: ZoomStore(file: file))
        let one = URL(string: "http://127.0.0.1:59998/a")!, two = URL(string: "http://localhost:59998/")!
        b.active.load(one); b.zoom(1); b.zoom(1)
        #expect(b.active.webView?.pageZoom == 1.25)
        #expect(b.newTab(url: one).webView?.pageZoom == 1.25)
        #expect(b.newTab(url: two).webView?.pageZoom == 1)
        #expect(Browser(zooms: ZoomStore(file: file)).zoom(for: one) == 1.25)
        b.select(b.tabs[0]); b.zoom(0)
        #expect(file.load() == [:])
        for _ in 0..<30 { b.zoom(-1) }
        #expect(b.zoom(for: one) == 0.5)
    }

    @Test func paletteSearch() {
        func item(_ t: String, _ s: String = "") -> PaletteItem { PaletteItem(id: t, title: t, subtitle: s, icon: .symbol("x")) {} }
        let items = [item("Haber IŞIK"), item("Işık Projesi"), item("Posta", "is.example"), item("İstanbul")]
        let find = { PaletteSearch.filter(items, $0).map(\.title) }
        #expect(find("isik") == ["Işık Projesi", "Haber IŞIK"])      // başta geçen önce, ı/i ve ş/s fark etmez
        #expect(find("proje ışık") == ["Işık Projesi"])
        #expect(find("istan") == ["İstanbul"])
        #expect(find("example") == ["Posta"])
        #expect(find("").count == 4 && find("zzz").isEmpty)
    }

    @Test func paletteKeyboardOpensTab() async throws {
        let b = Browser(); let first = b.active
        first.load(URL(string: "about:blank")!)
        let second = b.newTab(url: URL(string: "about:blank#ikinci")!)
        b.select(first)
        let w = host(b); defer { w.close() }
        b.showsPalette = true
        try await eventually("palet odaklandı") { find(PaletteField.Field.self, in: w.contentView)?.currentEditor() != nil }
        let f = find(PaletteField.Field.self, in: w.contentView)!
        f.currentEditor()!.insertText("ikinci")
        try await Task.sleep(for: .milliseconds(150))
        (f.currentEditor() as! NSTextView).doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(b.active === second && !b.showsPalette)
    }

    @Test func lsofParsing() {
        let r = LocalServers.parse("p12\ncnode\nf3\nn*:5173\nf4\nn[::1]:5173\np40\ncPython\nf3\nn127.0.0.1:3000\n")
        #expect(r.map(\.port) == [3000, 5173] && r.map(\.command) == ["Python", "node"] && r[1].pid == 12)
        #expect(LocalServers.isDeveloperProcess("/opt/homebrew/bin/node"))
        #expect(LocalServers.isDeveloperProcess("/Applications/Docker.app/Contents/MacOS/com.docker.backend"))
        #expect(!LocalServers.isDeveloperProcess("/Applications/Spotify.app/Contents/MacOS/Spotify"))
        #expect(!LocalServers.isDeveloperProcess("/Users/a/Library/Application Support/Figma/FigmaAgent.app/Contents/MacOS/figma_agent"))
        #expect(LocalServers.isDeveloperProcess("/Users/a/Library/Application Support/Herd/bin/php84"))
        #expect(!LocalServers.isDeveloperProcess("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"))
        #expect(LocalServers.title(in: "<head><TITLE lang=tr> Benim App </TITLE>") == "Benim App")
    }

    /// Gerçek bir sunucu açılınca bulunmalı, kapanınca listeden düşmeli.
    @Test func findsRunningServer() async throws {
        let site = try Site(["index.html": "<title>Deneme Sunucusu</title>"])
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        p.arguments = ["-I", "-m", "http.server", "18743", "--bind", "127.0.0.1"]
        p.currentDirectoryURL = site.root
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        let l = LocalServers()
        try await eventually("bulundu") { await l.refresh(force: true); return l.servers.contains { $0.port == 18743 } }
        let s = l.servers.first { $0.port == 18743 }
        #expect(s?.title == "Deneme Sunucusu" && s?.project == site.root.lastPathComponent)
        p.terminate(); p.waitUntilExit()
        try await eventually("listeden düştü") { await l.refresh(); return !l.servers.contains { $0.port == 18743 } }
    }

    @Test(arguments: [
        ("http://localhost:3000/", SiteEnvironment.local), ("http://127.0.0.1", .local), ("http://192.168.1.5:80", .local),
        ("http://172.32.0.1", .hidden), ("http://app.test", .local), ("https://staging.firma.com", .test),
        ("https://api-dev.firma.com", .test), ("https://test.com", .hidden), ("https://firma.com", .hidden),
        ("https://device.firma.com", .hidden), ("about:blank", .hidden),
    ])
    func environmentGuess(address: String, expected: SiteEnvironment) {
        #expect(SiteEnvironment.of(URL(string: address), marked: [:]) == expected)
    }

    @Test func environmentMarks() {
        let marks: [String: SiteEnvironment] = ["firma.com": .production, "localhost:3000": .hidden]
        let env = { SiteEnvironment.of(URL(string: $0), marked: marks) }
        #expect(env("https://FIRMA.com/x") == .production)
        #expect(env("https://staging.firma.com") == .test)      // işaret yalnızca o adrese ait
        #expect(env("http://localhost:3000") == .hidden && env("http://localhost:3001") == .local)
    }

    /// Yalnızca istenen sitenin verisi silinmeli.
    @Test func deletesOnlyThisSite() async throws {
        #expect(SiteData.matches("app.ornek.com", record: "ornek.com") && !SiteData.matches("baskaornek.com", record: "ornek.com"))
        let store = WKWebsiteDataStore.nonPersistent()
        let b = Browser(configuration: WebEngine.makeConfiguration(store: store))
        for host in ["ornek.com", "diger.com"] {
            let c = HTTPCookie(properties: [.domain: host, .path: "/", .name: "a", .value: "1", .expires: Date.now + 999])!
            await store.httpCookieStore.setCookie(c)
            let w = WebEngine.makeWebView(configuration: b.configuration)
            w.loadHTMLString("<title>hazır</title>", baseURL: URL(string: "https://\(host)/")!)
            try await eventually("sayfa") { w.title == "hazır" && !w.isLoading }
            _ = try await w.evaluateJavaScript("localStorage.setItem('k','v')")
        }
        await SiteData.delete(.cookies, for: "app.ornek.com", in: store)
        #expect(await store.httpCookieStore.allCookies().map(\.domain) == ["diger.com"])
        #expect(await !SiteData.records(for: "ornek.com", .everything, in: store).isEmpty)       // yerel depo durur
        await SiteData.delete(.everything, for: "ornek.com", in: store)
        #expect(await SiteData.records(for: "ornek.com", .everything, in: store).isEmpty)
        #expect(await !SiteData.records(for: "diger.com", .everything, in: store).isEmpty)
    }

    /// Her boyut sayfaya gerçek cihaz genişliğini bildirmeli; bağlantılar hepsinde birlikte açılmalı.
    @Test func deviceSizes() async throws {
        let site = try Site([
            "a.html": "<title>A</title><meta name=viewport content='width=device-width'><a id=l href=b.html>b</a><input id=i>",
            "b.html": "<title>B</title>b"])
        let b = Browser(); let w = host(b); defer { w.close() }
        let t = b.active
        t.load(site["a.html"])
        try await eventually("yüklendi") { t.title == "A" && !t.isLoading }
        t.setDevices([.phone, .tablet, .laptop])
        #expect(t.mirrors.map(\.device) == [.tablet, .laptop])
        for d in t.devices {
            let page = try #require(t.page(for: d)?.webView)
            try await eventually("\(d.name) genişliği") {
                guard let width = try? await page.evaluateJavaScript("document.title=='A' ? innerWidth : 0") as? Int else { return false }
                return abs(width - Int(d.size.width)) <= 2
            }
        }
        // Aynadaki bağlantı
        _ = try await t.mirrors[0].webView.evaluateJavaScript("document.getElementById('l').click()")
        try await eventually("hepsi B") { t.title == "B" && !t.isLoading && t.mirrors.allSatisfy { $0.webView.title == "B" && !$0.webView.isLoading } }
        t.goBack()
        try await eventually("hepsi geri döndü") { t.title == "A" && t.mirrors.allSatisfy { $0.webView.title == "A" && !$0.webView.isLoading } }

        // Aynadaki dolu form da uyutmayı engeller; uyuyunca aynalar da bellekten çıkar.
        let mirror = t.mirrors[0].webView
        _ = try await mirror.evaluateJavaScript("document.getElementById('i').focus(); document.execCommand('insertText',false,'x')")
        try await Task.sleep(for: .milliseconds(100))
        b.newTab()
        await t.sleepIfIdle()
        #expect(t.webView != nil)
        _ = try await mirror.evaluateJavaScript("document.getElementById('i').value=''")
        await t.sleepIfIdle()
        #expect(t.webView == nil && t.mirrors.isEmpty)
        b.select(t)
        #expect(t.mirrors.count == 2)

        t.setDevices([])
        #expect(t.mirrors.isEmpty && t.webView?.pageZoom == 1)
        t.toggle(.phone); t.toggle(.phone)
        #expect(t.devices.isEmpty)
    }

    @Test func inspectorIsAvailable() {
        let b = Browser(); b.active.load(URL(string: "about:blank")!)
        #expect(b.active.webView!.isInspectable)
        #expect(Inspector.isAvailable(for: b.active.webView!))
        #expect(!Inspector.isVisible(for: b.active.webView!))
        #expect(b.configuration.preferences.value(forKey: "developerExtrasEnabled") as? Bool == true)
    }
}
