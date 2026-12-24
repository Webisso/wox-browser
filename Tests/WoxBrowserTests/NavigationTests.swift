import AppKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct NavigationTests {
    let site: Site
    init() throws {
        site = try Site(["bir.html": "<title>Bir</title><a id=l href=iki.html>iki</a>",
                         "iki.html": "<title>İki</title>iki"])
    }

    @Test func backAndForward() async throws {
        let b = Browser(); let t = b.active
        t.load(site["bir.html"])
        try await eventually("ilk sayfa") { t.title == "Bir" && !t.isLoading }
        #expect(!t.canGoBack)
        _ = try await t.webView!.evaluateJavaScript("document.getElementById('l').click()")
        try await eventually("ikinci sayfa") { t.title == "İki" && t.canGoBack }
        t.goBack()
        try await eventually("geri") { t.title == "Bir" && t.canGoForward }
        #expect(t.url?.lastPathComponent == "bir.html")
        t.goForward()
        try await eventually("ileri") { t.title == "İki" }
    }

    @Test func failurePageAndRecovery() async throws {
        let b = Browser(); let t = b.active
        t.load(site["bir.html"])
        try await eventually("ilk sayfa") { t.title == "Bir" && !t.isLoading }
        t.load(URL(string: "http://127.0.0.1:1/")!)
        try await eventually("hata") { t.failure != nil }
        #expect(t.url?.absoluteString == "http://127.0.0.1:1/")
        #expect(t.canGoBack)
        t.goBack()
        #expect(t.failure == nil)
        #expect(t.url?.lastPathComponent == "bir.html")
    }

    @Test func blockedPortFromLink() async throws {
        let s = try Site(["p.html": "<title>P</title><a id=l href='http://127.0.0.1:6000/x'>x</a>"])
        let b = Browser(); let t = b.active
        t.load(s["p.html"])
        try await eventually("sayfa") { t.title == "P" && !t.isLoading }
        _ = try await t.webView!.evaluateJavaScript("document.getElementById('l').click()")
        try await eventually("engellendi") { t.failure?.problem == .blockedPort }
        #expect(t.url?.port == 6000 && t.canGoBack)
        #expect(!PageProblem.isBlockedPort(URL(string: "http://localhost:3000")!) && !PageProblem.isBlockedPort(URL(string: "https://a.com")!))
    }

    @Test func addressFieldKeyboard() async throws {
        let b = Browser(); let w = host(b)
        let f = try #require(find(AddressField.Field.self, in: w.contentView))
        try await eventually("açılışta odak") { f.currentEditor() != nil }

        // Yaz + Return
        f.currentEditor()!.insertText(site["bir.html"].absoluteString)
        (f.currentEditor() as! NSTextView).doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await eventually("sayfa") { b.active.title == "Bir" }
        try await eventually("adres güncellendi") { f.stringValue == b.active.url?.absoluteString }

        // ⌘L tümünü seçer, Esc yazılanı geri alır
        b.focusAddress()
        try await eventually("tümü seçili") {
            f.currentEditor()?.selectedRange.length == (f.stringValue as NSString).length && !f.stringValue.isEmpty
        }
        f.currentEditor()!.insertText("yarım")
        #expect(f.stringValue == "yarım")
        (f.currentEditor() as! NSTextView).doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(f.stringValue == b.active.url?.absoluteString)
        try await eventually("odak sayfada") { w.firstResponder === b.active.webView }
    }
}
