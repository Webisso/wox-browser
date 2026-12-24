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
        let b = Browser(zoomFile: file)
        let one = URL(string: "http://127.0.0.1:1/a")!, two = URL(string: "http://localhost:1/")!
        b.active.load(one); b.zoom(1); b.zoom(1)
        #expect(b.active.webView?.pageZoom == 1.25)
        #expect(b.newTab(url: one).webView?.pageZoom == 1.25)
        #expect(b.newTab(url: two).webView?.pageZoom == 1)
        #expect(Browser(zoomFile: file).zoom(for: one) == 1.25)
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

    @Test func inspectorIsAvailable() {
        let b = Browser(); b.active.load(URL(string: "about:blank")!)
        #expect(b.active.webView!.isInspectable)
        #expect(Inspector.isAvailable(for: b.active.webView!))
        #expect(!Inspector.isVisible(for: b.active.webView!))
        #expect(b.configuration.preferences.value(forKey: "developerExtrasEnabled") as? Bool == true)
    }
}
