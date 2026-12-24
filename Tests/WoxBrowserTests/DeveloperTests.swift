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

    @Test func inspectorIsAvailable() {
        let b = Browser(); b.active.load(URL(string: "about:blank")!)
        #expect(b.active.webView!.isInspectable)
        #expect(Inspector.isAvailable(for: b.active.webView!))
        #expect(!Inspector.isVisible(for: b.active.webView!))
        #expect(b.configuration.preferences.value(forKey: "developerExtrasEnabled") as? Bool == true)
    }
}
