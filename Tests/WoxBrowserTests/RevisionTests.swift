import AppKit
import SwiftUI
import Testing
import WebKit
@testable import WoxBrowser

/// Yerel dosyalar, indirme bildirimi, adres önerileri, yazım ayarı ve kısa bağlantılar.
@Suite(.timeLimit(.minutes(1))) struct RevisionTests {
    // MARK: Yerel dosyalar

    private func files() throws -> Site {
        let site = try Site([:])
        try Data(#"{"ad":"Işık"}"#.utf8).write(to: site["v.json"])
        try Data("ad: Işık\n".utf8).write(to: site["a.yaml"])
        try Data("const a = 'ğ'\n".utf8).write(to: site["a.ts"])
        try Data([0x50, 0x4B, 3, 4, 0, 0, 0xFF]).write(to: site["p.zip"])
        try Data([0x50, 0x4B, 3, 4, 0, 0, 0xFF]).write(to: site["b.docx"])
        try Data([0x49, 0xFE, 0xFD]).write(to: site["eski.txt"])        // windows-1254: "Işı"
        return site
    }

    @Test func fileKinds() throws {
        let s = try files()
        #expect(LocalFile.kind(s["v.json"]) == .web && LocalFile.kind(s["yok.zip"]) == .web)
        #expect(LocalFile.kind(s["a.yaml"]) == .text(mime: "text/plain") && LocalFile.kind(s["a.ts"]) == .text(mime: "text/plain"))
        #expect(LocalFile.kind(s["eski.txt"]) == .text(mime: "text/plain"))
        #expect(LocalFile.kind(s["p.zip"]) == .preview && LocalFile.kind(s["b.docx"]) == .preview && LocalFile.kind(s.root) == .preview)
        #expect(LocalFile.opensInTab(s["v.json"]) && LocalFile.opensInTab(s["b.docx"]) && !LocalFile.opensInTab(s["p.zip"]))
        // Çok baytlı harf ortadan kesilse de metindir.
        #expect(LocalFile.isText(Data("aş".utf8).dropLast(), known: false) && !LocalFile.isText(Data([0xC3, 0x28, 0x41, 0x41, 0x41]), known: false))
    }

    @Test func filesOpenInTab() async throws {
        let s = try files(), b = Browser(), t = b.active
        func body() async throws -> String { try await t.webView?.evaluateJavaScript("document.body.innerText") as? String ?? "" }
        t.load(s["v.json"])
        try await eventually("json ağacı") { try await t.webView?.evaluateJavaScript("!!document.getElementById('wox-json')") as? Bool == true }
        #expect(try await body().contains("Işık") && t.displayTitle == "v.json")
        t.load(s["a.yaml"])
        try await eventually("yaml") { try await body() == "ad: Işık\n" }
        #expect(t.url == s["a.yaml"] && b.downloads.items.isEmpty)
        try Data("yeni".utf8).write(to: s["a.yaml"]); t.reload()
        try await eventually("yenilendi") { try await body() == "yeni" }
        t.load(s["eski.txt"])
        try await eventually("eski kodlama") { try await body() == "Işı" }
        #expect(t.canGoBack); t.goBack()
        try await eventually("metnin altındaki sayfaya döner") { try await body().contains("Işık") && t.url == s["v.json"] && !t.canGoBack }
        t.load(s["b.docx"])
        #expect(t.previewFile == s["b.docx"] && t.webView == nil && !t.isSleeping && t.displayTitle == "b.docx" && t.failure == nil)
        t.load(s["v.json"])
        #expect(t.previewFile == nil && t.webView != nil && t.displayTitle == "v.json")
    }

    // MARK: İndirme bildirimi

    @Test func downloadNoticeAndOpening() async throws {
        let site = try Site(["a.html": "<title>A</title><a id=l href=/ek.txt>indir</a>", "ek.txt": "merhaba"])
        let s = try await Server(18781, site), settings = AppSettings()
        settings.values.downloadFolder = try Site([:]).root.path
        let b = Browser(settings: settings), w = host(b); defer { w.close() }
        b.active.load(s["/a.html"])
        try await eventually("A") { b.active.title == "A" && !b.active.isLoading }
        _ = try await b.active.webView!.evaluateJavaScript("document.getElementById('l').click()")
        try await eventually("indi") { b.downloads.items.first?.record.state == .finished }
        let item = try #require(b.downloads.items.first)
        #expect(b.notices.map(\.id) == [item.id])
        b.open(download: item)
        #expect(b.tabs.count == 2 && b.active.url == item.record.file)
        b.select(b.tabs[0]); b.open(download: item)
        #expect(b.tabs.count == 2 && b.activeID == b.tabs[1].id)        // açık sekmeye geçer
        try await eventually("bildirim kapandı") { b.notices.isEmpty }
    }

    // MARK: Öneriler

    private func link(_ s: String) -> URL { URL(string: s)! }

    @Test func suggestions() {
        let b = Browser(), engine = SearchEngine.google
        b.settings.values.showsSearchSuggestions = false
        for _ in 0..<3 { b.history.add(link("https://haber.com/git"), title: "Haber"); b.history.add(link("https://x.com/"), title: "X") }
        b.history.add(link("https://www.github.com/"), title: "GitHub"); b.history.add(link("http://github.com"), title: "GitHub")
        b.bookmarks.add(.folder("K", [.link("Gitlab", link("https://gitlab.com/"))]))
        let s = AddressSuggester()
        s.update("git", in: b)
        #expect(s.items.map(\.kind) == [.typed, .history, .history, .bookmark] && s.selection == 0 && s.picked == nil)
        #expect(s.items.map(\.title) == ["git", "GitHub", "Haber", "Gitlab"])        // adresi uyan önde, aynı site bir kez
        s.show(["GIT", "git nedir", "git kurulum"], for: "git", engine: engine)
        #expect(s.items.suffix(2).map(\.title) == ["git nedir", "git kurulum"])
        #expect(s.move(1) == s.items[1].url.absoluteString && s.picked?.title == "GitHub")
        s.show(["git geç geldi"], for: "git", engine: engine)
        #expect(s.items.count == 6)                                                   // gezerken liste değişmez
        #expect(s.move(-1) == "git" && s.move(-1) == "git kurulum" && s.move(1) == "git")
        s.update("", in: b)
        #expect(s.selection == nil && s.items.first?.kind == .history && !s.items.contains { $0.kind == .typed })
        s.close(); #expect(!s.isOpen && s.picked == nil)
        // Yazılan adresse aranmaz, açılır.
        s.update("ornek.com", in: b); #expect(s.items[0].detail == "Adresi aç" && s.items[0].url == link("https://ornek.com"))
    }

    @Test func onlySearchesAreSent() {
        for q in ["hava durumu", "swift", "c++ nedir: giriş"] { #expect(AddressSuggester.isSearchable(q), "\(q)") }
        for q in ["", "ornek.com", "localhost:30", "http://a", "a@b.com", "ic-sunucu/yol", "wox://gecmis", String(repeating: "a", count: 200)] {
            #expect(!AddressSuggester.isSearchable(q), "\(q)")
        }
        #expect(SearchSuggestions.parse(Data(#"["a",["ab","aç"],[],{"x":1}]"#.utf8)) == ["ab", "aç"])
        #expect(SearchSuggestions.parse(Data()).isEmpty && SearchSuggestions.parse(Data("<html>".utf8)).isEmpty)
    }

    /// Klavyeyle: yaz, aşağı ok, Return.
    @Test func suggestionFromKeyboard() async throws {
        let site = try Site(["bir.html": "<title>Bir</title>"]), server = try await Server(18782, site)
        let b = Browser(); b.settings.values.showsSearchSuggestions = false
        b.history.add(server["/bir.html"], title: "Birinci")
        let w = host(b); defer { w.close() }
        let f = try #require(addressBar(in: w.contentView))
        try await eventually("odak") { f.currentEditor() != nil }
        f.currentEditor()!.insertText("birinci")
        #expect(b.suggester.items.count == 2)
        let editor = f.currentEditor() as! NSTextView
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        try await Task.sleep(for: .milliseconds(100))
        #expect(f.stringValue == server["/bir.html"].absoluteString && !editor.isAutomaticSpellingCorrectionEnabled)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await eventually("açıldı") { b.active.title == "Bir" }
        #expect(!b.suggester.isOpen)
    }

    // MARK: Yazım ve kısa bağlantılar

    @Test func typingAid() throws {
        let name = "wox-test-\(UUID().uuidString)", d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        TypingAid.apply(false, defaults: d)
        #expect(d.object(forKey: "NSAutomaticSpellingCorrectionEnabled") as? Bool == false && d.object(forKey: "WebAutomaticSpellingCorrectionEnabled") as? Bool == false)
        // Açık sayfalarda da değişir.
        let selector = #selector(NSTextView.toggleAutomaticSpellingCorrection(_:))
        let pages = (0..<2).map { _ in WebEngine.makeWebView(configuration: WebEngine.makeConfiguration(store: .nonPersistent())) }
        TypingAid.apply(false, to: pages, defaults: d)
        #expect(pages.allSatisfy { !TypingAid.isOn(selector, in: $0) })
        TypingAid.apply(true, to: pages, defaults: d)
        #expect(pages.allSatisfy { TypingAid.isOn(selector, in: $0) == NSSpellChecker.isAutomaticSpellingCorrectionEnabled })
        #expect(!Preferences().correctsTyping)
    }

    @Test func quickLinksAreSaved() throws {
        let file = JSONFile<StartDesign>(url: try Site([:])["y.json"])
        try Data(#"{"showsTitle":false}"#.utf8).write(to: file.url)
        let s = StartStore(file: file)
        #expect(s.design.quickLinks == [.gmail, .drive, .meet])
        s.design.quickLinks.remove(.drive)
        #expect(StartStore(file: file).design.quickLinks == [.gmail, .meet])
    }
}
