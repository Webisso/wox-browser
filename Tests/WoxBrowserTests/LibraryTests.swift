import AppKit
import WebKit
import Testing
@testable import WoxBrowser

/// Yanıt başlıklarını da belirleyebilen küçük test sunucusu.
final class Server {
    let port: Int
    private let process = Process()
    init(_ port: Int, _ site: Site) async throws {
        self.port = port
        let code = """
        import http.server,sys
        class H(http.server.SimpleHTTPRequestHandler):
            def end_headers(self):
                if self.path.startswith('/ek'): self.send_header('Content-Disposition','attachment; filename="rapor.txt"')
                super().end_headers()
            def log_message(self,*a): pass
        http.server.ThreadingHTTPServer(('127.0.0.1',\(port)),H).serve_forever()
        """
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", code]
        process.currentDirectoryURL = site.root
        process.standardError = FileHandle.nullDevice
        try process.run()
        let url = self["/"]
        try await eventually("sunucu") { (try? await URLSession.shared.data(from: url)) != nil }
    }
    subscript(path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }
    deinit { process.terminate() }
}

@Suite(.timeLimit(.minutes(1))) struct LibraryTests {
    @Test func historyStore() throws {
        let file = try Site([:])["g.sqlite"]
        let h = HistoryStore(file: file)
        let a = URL(string: "https://a.com/%C4%B1%C5%9F%C4%B1k")!, b = URL(string: "https://b.com/100%25_x")!
        h.add(a, title: "", date: .now - 7200); h.updateTitle(a, "İlk Sayfa")
        h.add(b, title: "Biri"); h.add(b, title: "Biri")                  // yenileme tek kayıt
        h.add(URL(string: "about:blank")!, title: "x")
        #expect(h.visits().map(\.title) == ["Biri", "İlk Sayfa"])
        #expect(h.visits(matching: "ILK").count == 1 && h.visits(matching: "isik").count == 1)
        #expect(h.visits(matching: "%").count == 1 && h.visits(matching: "' OR 1=1").isEmpty)
        #expect(HistoryStore(file: file).visits().count == 2)
        h.add(a, title: "İlk Sayfa"); #expect(h.suggestions("a.com").count == 1)
        h.clear(since: .now - 3600); #expect(h.visits().map(\.url) == [a])
        h.removeOlder(than: .now); #expect(h.visits().isEmpty)
    }

    @Test func visitsAreRecorded() async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>"])
        let s = try await Server(18751, site)
        let settings = AppSettings()
        let b = Browser(settings: settings); let t = b.active
        t.load(s["/a.html"])
        try await eventually("A") { b.history.visits().first?.title == "A" }
        _ = try await t.webView!.evaluateJavaScript("history.pushState({},'','/spa')")
        try await eventually("adres değişimi") { b.history.visits().first?.url.path == "/spa" }
        settings.values.savesHistory = false
        t.load(s["/b.html"])
        try await eventually("B") { t.title == "B" && !t.isLoading }
        try await Task.sleep(for: .milliseconds(100))
        #expect(b.history.visits().count == 2)
        let temp = Browser(isTemporary: true)
        temp.active.load(s["/a.html"])
        try await eventually("A geçici") { temp.active.title == "A" && !temp.active.isLoading }
        #expect(temp.history.visits().isEmpty)
    }

    @Test func downloadNames() throws {
        #expect(DownloadStore.safeName("../../.zshrc") == "_.._.zshrc" || !DownloadStore.safeName("../../.zshrc").contains("/"))
        #expect(!DownloadStore.safeName("../../.zshrc").hasPrefix(".") && DownloadStore.safeName("...") == "indirme")
        let site = try Site(["a.tar": "", "a 2.tar": ""])
        #expect(DownloadStore.freeURL(for: "a.tar", in: site.root).lastPathComponent == "a 3.tar")
        #expect(DownloadStore.freeURL(for: "b", in: site.root).lastPathComponent == "b")
    }

    @Test func downloadsFile() async throws {
        let site = try Site(["a.html": "<title>A</title><a id=l href=/ek.txt>indir</a><a id=z href=/paket.zip>zip</a>",
                             "ek.txt": "merhaba", "paket.zip": "PK"])
        let s = try await Server(18752, site)
        let target = try Site([:]), settings = AppSettings()
        settings.values.downloadFolder = target.root.path
        let file = JSONFile<[DownloadItem.Record]>(url: target["liste.json"])
        let b = Browser(settings: settings, downloads: DownloadStore(file: file, settings: settings)); let t = b.active
        t.load(s["/a.html"])
        try await eventually("A") { t.title == "A" && !t.isLoading }

        // Content-Disposition: attachment
        _ = try await t.webView!.evaluateJavaScript("document.getElementById('l').click()")
        try await eventually("indi") { b.downloads.items.first?.record.state == .finished }
        let saved = target["rapor.txt"]
        #expect(try String(contentsOf: saved, encoding: .utf8).hasSuffix("merhaba"))
        #expect(try saved.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        #expect(t.url?.path == "/a.html" && t.failure == nil)

        // Gösterilemeyen tür
        _ = try await t.webView!.evaluateJavaScript("document.getElementById('z').click()")
        try await eventually("zip indi") { b.downloads.items.first?.record.name == "paket.zip" && b.downloads.running.isEmpty }
        // Yalnızca indirme için açılan sekme kapanır
        b.newTab(url: s["/ek.txt"])
        try await eventually("ikinci kopya") { FileManager.default.fileExists(atPath: target["rapor 2.txt"].path) }
        #expect(b.tabs.count == 1)

        #expect(DownloadStore(file: file).items.map(\.record.name) == ["rapor 2.txt", "paket.zip", "rapor.txt"])
        b.downloads.clearFinished()
        #expect(b.downloads.items.isEmpty && FileManager.default.fileExists(atPath: saved.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.root.path).allSatisfy { !$0.hasSuffix("indiriliyor") })
    }

    @Test func cookieEditingAndCopy() async throws {
        let a = WKWebsiteDataStore.nonPersistent(), b = WKWebsiteDataStore.nonPersistent()
        var d = CookieDraft(domain: ".ornek.com")
        #expect(d.cookie == nil)
        d.name = "oturum"; d.value = "ç=1;x"; d.isSecure = true; d.isHTTPOnly = true; d.expires = .now + 5000
        d.value = "abc=="; d.sameSite = HTTPCookieStringPolicy.sameSiteLax.rawValue
        let first = try #require(d.cookie)
        #expect(CookieTools.applies(first, to: "app.ornek.com") && CookieTools.applies(first, to: "ornek.com"))
        #expect(!CookieTools.applies(first, to: "xornek.com"))
        await a.httpCookieStore.setCookie(first)
        let stored = try #require(await a.httpCookieStore.allCookies().first)
        #expect(stored.isSecure && stored.isHTTPOnly && stored.sameSitePolicy == .sameSiteLax && stored.value == "abc==")
        // Adı değişince eskisi kalmamalı
        var e = CookieDraft(stored); e.name = "yeni"
        await CookieTools.replace(stored, with: e.cookie!, in: a.httpCookieStore)
        #expect(await a.httpCookieStore.allCookies().map(\.name) == ["yeni"])
        await CookieTools.copy(a.httpCookieStore.allCookies(), to: b.httpCookieStore)
        let copy = try #require(await b.httpCookieStore.allCookies().first)
        #expect(copy.name == "yeni" && copy.isHTTPOnly && copy.expiresDate != nil)
        #expect(CookieTools.json([copy]).contains("\"httpOnly\" : true"))
    }

    @Test func webStorage() async throws {
        let w = WebEngine.makeWebView(configuration: WebEngine.makeConfiguration(store: .nonPersistent()))
        w.loadHTMLString("<title>x</title>", baseURL: URL(string: "https://ornek.com/")!)
        try await eventually("sayfa") { w.title == "x" && !w.isLoading }
        await WebStorage.local.set("a'b", "{\"x\":1}", in: w)
        #expect(await WebStorage.local.entries(in: w) == ["a'b": "{\"x\":1}"])
        #expect(try await w.evaluateJavaScript("localStorage.getItem(\"a'b\")") as? String == "{\"x\":1}")
        await WebStorage.local.set("a'b", nil, in: w)
        #expect(await WebStorage.local.entries(in: w).isEmpty)
        #expect(await WebStorage.session.entries(in: w).isEmpty)
        #expect(StoragePage.pretty("{\"x\":1}") != nil && StoragePage.pretty("{x") == nil)
    }

    @Test func jsonViewer() async throws {
        let many = (0..<450).map { "{\"no\":\($0)}" }.joined(separator: ",")
        let site = try Site([:])
        try Data("{\"id\":12345678901234567890,\"ad\":\"<b>Işık</b>\",\"liste\":[\(many)],\"bos\":null}".utf8).write(to: site["v.json"])
        try Data("{bozuk".utf8).write(to: site["k.json"])
        let s = try await Server(18753, site)
        let b = Browser(); let w = host(b); defer { w.close() }
        let t = b.active; t.load(s["/v.json"])
        let js = { (code: String) in try await t.webView!.evaluateJavaScript(code) }
        try await eventually("ağaç") { try await js("!!document.getElementById('wox-json')") as? Bool == true }
        let text = try await js("document.getElementById('tree').innerText") as? String ?? ""
        #expect(text.contains("12345678901234567890"), "\(text.prefix(300))")
        #expect(text.contains("<b>Işık</b>"), "\(text.prefix(300))")
        #expect(text.contains("[450]"))
        #expect(try await js("document.querySelectorAll('b').length") as? Int == 0)
        // Arama 200'lük ilk parçanın dışındaki öğeyi bulup ağaçta açmalı
        _ = try await js("(()=>{const i=document.getElementById('wox-json');i.value='431';i.dispatchEvent(new Event('input'))})()")
        try await eventually("sonuç") { try await js("document.querySelectorAll('.hit').length") as? Int == 1 }
        #expect(try await js("document.querySelector('.hit').innerText") as? String == "liste[431].no: 431")
        _ = try await js("document.querySelector('.hit').click()")
        #expect(try await js("document.querySelector('.on').innerText") as? String == "\"no\": 431")
        t.load(s["/k.json"])
        try await eventually("bozuk") { t.url?.path == "/k.json" && !t.isLoading }
        try await Task.sleep(for: .milliseconds(150))
        #expect(try await js("document.body.innerText") as? String == "{bozuk")
    }

    /// Geçmiş ve indirilenler sekmede açılır, ikinci kez açılmaz, uyumaz ve oturumda kalır.
    @Test func internalPagesOpenInTabs() async throws {
        let site = try Site(["a.html": "<title>A</title>"])
        let session = JSONFile<Session>(url: site["oturum.json"])
        let b = Browser(sessionFile: session); let win = host(b); defer { win.close() }
        b.show(.history)
        #expect(b.tabs.count == 1 && b.active.internalPage == .history && b.active.displayTitle == "Geçmiş")   // boş sekme kullanılır
        b.show(.downloads); b.show(.history); b.show(.downloads)
        #expect(b.tabs.map(\.internalPage) == [.history, .downloads] && b.activeID == b.tabs[1].id)
        b.sleepIdleTabs(after: 0)
        #expect(b.tabs.allSatisfy { !$0.isSleeping && $0.webView == nil })
        b.saveSession()
        #expect(Browser(sessionFile: session).tabs.map(\.internalPage) == [.history, .downloads])
        // Aynı sekmede web sayfasına geçilebilir ve adresle geri dönülebilir
        b.active.load(site["a.html"])
        try await eventually("sayfa") { b.active.title == "A" && b.active.internalPage == nil && !b.active.isLoading }
        b.open(address: "wox://gecmis")
        #expect(b.active.internalPage == .history && b.active.webView == nil && b.history.visits().isEmpty)
        #expect(AddressParser.url(for: "wox://yok")?.absoluteString.hasPrefix(SearchEngine.google.prefix) == true)
    }

    @Test func interruptedDownloadIsMarked() throws {
        let file = JSONFile<[DownloadItem.Record]>(url: try Site([:])["l.json"])
        try file.save([.init(name: "x.zip")])
        #expect(DownloadStore(file: file).items.first?.record.state == .failed)
    }
}
