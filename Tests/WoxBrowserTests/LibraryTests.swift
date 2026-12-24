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

    @Test func interruptedDownloadIsMarked() throws {
        let file = JSONFile<[DownloadItem.Record]>(url: try Site([:])["l.json"])
        try file.save([.init(name: "x.zip")])
        #expect(DownloadStore(file: file).items.first?.record.state == .failed)
    }
}
