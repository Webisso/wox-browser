import AppKit
import Testing
@testable import WoxBrowser

/// Sitelerin Mac'teki uygulamaları açması.
@Suite(.timeLimit(.minutes(1))) struct AppLinkTests {
    /// Gerçek uygulama açmadan sorulanları ve açılanları toplar.
    final class Desk {
        var asked: [AppLinks.Request] = [], opened: [URL] = []
        var answer = AppLinks.Answer.open
        var input = Date.now
        let links: AppLinks

        init(file: JSONFile<Set<String>>? = nil) {
            links = AppLinks(file: file)
            links.find = { ["deneme", "mailto"].contains($0.scheme) ? URL(filePath: "/System/Applications/Notes.app") : nil }
            links.launch = { [weak self] url, _ in self?.opened.append(url) }
            links.ask = { [weak self] r, _ in self?.asked.append(r); return self?.answer ?? .cancel }
            links.lastInput = { [weak self] in self?.input ?? .now }
        }
    }

    private func open(_ html: String, _ desk: Desk) async throws -> (Browser, PageServer) {
        let server = try await PageServer(["/": "<title>Giriş</title>\(html)", "/geri": "<title>Geri</title>"])
        let b = Browser(appLinks: desk.links)
        b.active.load(server["/"])
        try await eventually("sayfa") { b.active.title == "Giriş" && !b.active.isLoading }
        return (b, server)
    }

    private func run(_ js: String, _ b: Browser) async throws { _ = try await b.tabs[0].webView!.evaluateJavaScript(js + "; 0") }

    @Test(arguments: ["location.href = 'deneme://giris?kod=1'", "window.open('deneme://giris?kod=1')", "document.getElementById('l').click()",
                      "document.getElementById('b').click()", "document.getElementById('y').click()",
                      "const f = document.createElement('iframe'); f.src = 'deneme://giris?kod=1'; document.body.append(f)"])
    func everyWayOfOpeningAsks(_ js: String) async throws {
        let desk = Desk()
        let (b, _) = try await open("<a id=l href='deneme://giris?kod=1'>aç</a><a id=b target=_blank href='deneme://giris?kod=1'>aç</a><button id=y onclick=\"setTimeout(() => location.assign('deneme://giris?kod=1'), 50)\">Giriş</button>", desk)
        b.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        b.tabs[0].webView!.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        try await run(js, b)
        try await eventually("açıldı") { desk.opened == [URL(string: "deneme://giris?kod=1")!] }
        #expect(desk.asked.count == 1 && desk.asked[0].site == "127.0.0.1" && desk.asked[0].canRemember)
        #expect(b.tabs.count == 1 && b.active.title == "Giriş" && b.active.failure == nil)
        #expect(b.active.url?.path() == "/")
    }

    @Test func emptyPopupCloses() async throws {
        let desk = Desk()
        let (b, _) = try await open("", desk)
        b.tabs[0].webView!.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        try await run("const w = window.open(''); setTimeout(() => { w.location = 'deneme://a' }, 100)", b)
        try await eventually("açıldı") { desk.opened.count == 1 }
        #expect(b.tabs.count == 1 && b.active.title == "Giriş")
    }

    @Test func refusingAndRepeating() async throws {
        let desk = Desk()
        desk.answer = .cancel
        let (b, _) = try await open("", desk)
        try await run("location.href = 'deneme://a'", b)
        try await eventually("soruldu") { desk.asked.count == 1 && !b.active.isAskingForApp }
        // Kullanıcı bir şeye basmadan sayfa yeniden soramaz.
        try await run("location.href = 'deneme://b'", b)
        try await Task.sleep(for: .milliseconds(300))
        #expect(desk.asked.count == 1 && desk.opened.isEmpty)
        desk.input = .now
        try await run("location.href = 'deneme://c'", b)
        try await eventually("yeniden soruldu") { desk.asked.count == 2 }
        #expect(desk.opened.isEmpty)
    }

    @Test func rememberedPerSite() async throws {
        let file = JSONFile<Set<String>>(url: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)/izin.json"))
        let desk = Desk(file: file)
        desk.answer = .always
        let (b, _) = try await open("", desk)
        try await run("location.href = 'deneme://a'", b)
        try await eventually("ilk") { desk.opened.count == 1 && !b.active.isAskingForApp }
        desk.input = .now
        try await run("location.href = 'deneme://b'", b)
        try await eventually("sormadan") { desk.opened.count == 2 }
        #expect(desk.asked.count == 1)
        #expect(AppLinks(file: file).allowed == ["127.0.0.1 → deneme"])
    }

    @Test func missingAppMailAndBlocked() async throws {
        let desk = Desk()
        let (b, _) = try await open("<a id=y href='yok://a'>y</a><a id=m href='mailto:a@b.c'>m</a><a id=s href='smb://sunucu/x'>s</a>", desk)
        try await run("location.href = 'yok://a'", b)
        try await run("document.getElementById('s').click()", b)
        try await Task.sleep(for: .milliseconds(300))
        #expect(b.message == nil && desk.asked.isEmpty)
        try await run("document.getElementById('y').click()", b)
        try await eventually("uyarı") { b.message?.contains("yüklü değil") == true }
        try await run("document.getElementById('m').click()", b)
        try await eventually("posta") { desk.opened.map(\.scheme) == ["mailto"] }
        #expect(desk.asked.isEmpty)
    }

    @Test func typedLinks() async throws {
        let desk = Desk()
        let b = Browser(appLinks: desk.links)
        b.open(address: "deneme://oda/5")
        try await eventually("açıldı") { desk.opened.count == 1 }
        #expect(b.active.url == nil && desk.asked[0].site == nil)
        #expect(desk.links.typed("yok://a") == nil && desk.links.typed("https://a.com") == nil && desk.links.typed("smb://a") == nil)
    }
}
