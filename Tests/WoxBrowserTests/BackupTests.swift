import Foundation
import Testing
import WebKit
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(2))) struct BackupTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")
    var file: URL { dir.appending(path: "a.woxyedek") }
    let password = "doğru parola 1"

    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

    private func manager(_ name: String, key: PasswordKey = MemoryKey()) -> ProfileManager {
        ProfileManager(root: dir.appending(path: name), vault: MemoryVault(), wiroVault: MemoryVault(), passwordKey: key)
    }

    private func cleanUp(_ m: ProfileManager) async throws {
        for p in m.profiles where p.id != Profile.firstID { await m.delete(p.id) }
        try await eventually("depolar kaldırıldı") { await m.removeLeftoverStores(); return m.toRemove.isEmpty }
    }

    /// Her bölümü dolu bir profil.
    private func fill(_ m: ProfileManager) async throws -> Profile {
        let p = m.add(name: "İş", colorHex: "#123456"), b = m.browser(for: p.id)
        b.bookmarks.add(.link("Örnek", URL(string: "https://example.com")!))
        b.history.add(URL(string: "https://example.com/gecmis")!, title: "Geçmiş")
        b.start.design.cardSize = .large
        b.zooms.set(1.5, for: "example.com")
        try b.passwords?.set("gizli-şifre", site: "example.com", user: "ali")
        b.passwords?.never = ["sorma.com"]
        let server = SSHServer(name: "Sunucu", host: "10.0.0.1", user: "root")
        try await b.ssh.save(server, secret: .set("ssh-şifresi"))
        let database = SQLServer(name: "Veritabanı", host: "10.0.0.2", user: "kök", tunnel: server.id)
        try await b.sql.save(database, secret: .set("sql-şifresi"))
        try b.sql.save(SQLQuery(server: database.id, name: "Son siparişler", database: "dukkan", text: "SELECT * FROM siparisler"))
        let chat = m.folder(p.id).appending(path: "sohbetler/bir.json")
        try FileManager.default.createDirectory(at: chat.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: chat)
        try await m.claude.save("sk-ant-profil-1", for: p.id)
        try await m.wiro.save(WiroKeys(key: "wiro-anahtar", secret: "wiro-gizli"), for: p.id)
        let store = m.siteStore(p.id).httpCookieStore
        await store.setCookie(HTTPCookie(properties: [.name: "oturum", .value: "ali", .domain: "example.com", .path: "/", .secure: "TRUE",
                                                     .init("HttpOnly"): "TRUE", .expires: Date.now.addingTimeInterval(9999)])!)
        await store.setCookie(HTTPCookie(properties: [.name: "gecici", .value: "x", .domain: "example.com", .path: "/"])!)
        return p
    }

    @Test func everythingMovesToAnotherMac() async throws {
        let a = manager("a"), key = MemoryKey()
        let p = try await fill(a)
        a.settings.values.theme = .dark
        try await a.claude.save("sk-ant-ortak-1", for: nil)
        let entries = await a.backupEntries().filter { $0.item.profile != Profile.firstID }
        let kinds = Set(entries.filter { $0.item.profile == p.id }.map(\.item.kind))
        #expect(kinds == Set(BackupKind.allCases).subtracting([.settings, .images]))
        #expect(try await a.exportBackup(entries, to: file, password: password).isEmpty)
        try await cleanUp(a)        // aynı test sürecinde depo kimliği çakışmasın

        // Dosyada hiçbir şey açık durmaz.
        let raw = try Data(contentsOf: file)
        for text in ["gizli-şifre", "ssh-şifresi", "sql-şifresi", "siparisler", "sk-ant-", "example.com"] { #expect(raw.range(of: Data(text.utf8)) == nil) }

        let b = manager("b", key: key)
        try await checkMoved(b, key, p, entries)
        try await cleanUp(b)
    }

    private func checkMoved(_ b: ProfileManager, _ key: MemoryKey, _ p: Profile, _ entries: [BackupIndex.Entry]) async throws {
        let index = try await b.readBackup(file, password: password)
        #expect(index.profiles.map(\.name) == ["İş"] && index.entries.count == entries.count)
        #expect(b.defaultTarget(of: index.profiles[0]) == .new)
        #expect(try await b.importBackup(file, password: password, index: index, items: Set(entries.map(\.item)), targets: [:]).isEmpty)
        #expect(b.settings.values.theme == .dark && b.claude.ownKey(for: nil) == "sk-ant-ortak-1")
        let q = try #require(b.profiles.last), r = b.browser(for: q.id)
        #expect(q.id == p.id && q.name == "İş" && q.colorHex == "#123456")
        #expect(r.bookmarks.items.map(\.title) == ["Örnek"] && r.history.visits().map(\.title) == ["Geçmiş"])
        #expect(r.start.design.cardSize == .large && r.zooms.values == ["example.com": 1.5])
        #expect(b.claude.ownKey(for: q.id) == "sk-ant-profil-1" && b.wiro.ownKeys(for: q.id)?.secret == "wiro-gizli")
        #expect(FileManager.default.fileExists(atPath: b.folder(q.id).appending(path: "sohbetler/bir.json").path))
        // Şifreler yeni Mac'in anahtarıyla açılır.
        #expect(key.asked == 0)
        let store = try #require(r.passwords), saved = try #require(store.items.first)
        #expect(try await store.password(of: saved) == "gizli-şifre" && store.never == ["sorma.com"])
        #expect(try await r.ssh.secret(of: #require(r.ssh.items.first)) == "ssh-şifresi")
        let database = try #require(r.sql.items.first)
        #expect(try await r.sql.secret(of: database) == "sql-şifresi" && database.tunnel == r.ssh.items.first?.id)
        #expect(r.sql.queries(of: database.id).map(\.text) == ["SELECT * FROM siparisler"])
        let cookies = await b.siteStore(q.id).httpCookieStore.allCookies()
        #expect(Set(cookies.map(\.name)) == ["oturum", "gecici"] && cookies.first { $0.name == "oturum" }?.isHTTPOnly == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.root.path).allSatisfy { !$0.hasPrefix("geri-yukleme") })
    }

    @Test func onlyTheSelectedPartsAreReplaced() async throws {
        let m = manager("a")
        try await checkReplacing(m)
        try await cleanUp(m)
    }

    /// Tarayıcılar bırakılmadan depoları kaldırılamıyor; bu yüzden ayrı işlev.
    private func checkReplacing(_ m: ProfileManager) async throws {
        let p = try await fill(m)
        let all = await m.backupEntries().filter { $0.item.profile == p.id }
        _ = try await m.exportBackup(all, to: file, password: password)
        let b = m.browser(for: p.id)
        b.bookmarks.add(.link("Sonradan", URL(string: "https://b.com")!))
        b.history.add(URL(string: "https://b.com")!, title: "Sonradan")
        let index = try await m.readBackup(file, password: password)
        _ = try await m.importBackup(file, password: password, index: index, items: [.init(profile: p.id, kind: .bookmarks)], targets: [p.id: .existing(p.id)])
        let now = m.browser(for: p.id)
        #expect(now !== b && m.profiles.count == 2)
        #expect(now.bookmarks.items.map(\.title) == ["Örnek"])
        #expect(now.history.visits().map(\.title) == ["Sonradan", "Geçmiş"])
        // Aynı yedek yeni profil olarak da eklenir; kimlikler çakışmaz.
        _ = try await m.importBackup(file, password: password, index: index, items: [.init(profile: p.id, kind: .ssh)], targets: [p.id: .new])
        #expect(m.profiles.count == 3 && Set(m.profiles.map(\.id)).count == 3)
        #expect(m.browser(for: m.profiles[2].id).ssh.items.map(\.host) == ["10.0.0.1"])
    }

    @Test func openWindowsComeBackWithRestoredTabs() async throws {
        let m = manager("a")
        try await checkOpenWindow(m)
        try await cleanUp(m)
    }

    private func checkOpenWindow(_ m: ProfileManager) async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>"]), p = m.add(name: "A")
        m.openWindow(p.id)
        let b = try #require(m.current)
        b.active.load(site["a.html"])
        let second = b.newTab(url: site["b.html"])
        try await eventually("yüklendi") { b.tabs.map(\.title) == ["A", "B"] }
        #expect(m.detach(second, from: b) != nil && m.openBrowsers.count == 2)
        let tabs = BackupItem(profile: p.id, kind: .tabs), marks = BackupItem(profile: p.id, kind: .bookmarks)
        _ = try await m.exportBackup([.init(item: tabs, detail: ""), .init(item: marks, detail: "")], to: file, password: password)
        let index = try await m.readBackup(file, password: password)

        // Sekmeler seçilmediyse iki pencere de sekmeleriyle geri gelir.
        _ = try await m.importBackup(file, password: password, index: index, items: [marks], targets: [p.id: .existing(p.id)])
        #expect(m.openBrowsers.count == 2 && m.openBrowsers.allSatisfy { $0.browser !== b })
        #expect(Set(m.openBrowsers.flatMap { $0.browser.tabs.map(\.title) }) == ["A", "B"])
        // Seçildiyse yedekteki sekmeler tek pencerede toplanır.
        _ = try await m.importBackup(file, password: password, index: index, items: [tabs], targets: [p.id: .existing(p.id)])
        #expect(m.openBrowsers.count == 1 && m.openBrowsers[0].browser.tabs.map(\.title) == ["A", "B"])
    }

    @Test func localStorageIsRestored() async throws {
        let m = manager("a")
        try await checkLocalStorage(m)
        try await cleanUp(m)
    }

    private func checkLocalStorage(_ m: ProfileManager) async throws {
        let p = m.add(name: "A"), q = m.add(name: "B")
        func page(_ id: Profile.ID) async throws -> WKWebView {
            let w = WebEngine.makeWebView(configuration: m.browser(for: id).configuration)
            w.loadHTMLString("<title>hazır</title>", baseURL: URL(string: "https://example.com/")!)
            try await eventually("sayfa") { w.title == "hazır" && !w.isLoading }
            return w
        }
        let writer = try await page(p.id)
        _ = try await writer.callAsyncJavaScript("localStorage.setItem('a','42')", contentWorld: .page)
        let item = BackupIndex.Entry(item: .init(profile: p.id, kind: .siteData), detail: "")
        _ = try await m.exportBackup([item], to: file, password: password)
        let index = try await m.readBackup(file, password: password)
        #expect(try await m.importBackup(file, password: password, index: index, items: [item.item], targets: [p.id: .existing(q.id)]).isEmpty)
        #expect(try await page(q.id).callAsyncJavaScript("return localStorage.getItem('a')", contentWorld: .page) as? String == "42")
        withExtendedLifetime(writer) {}
    }

    @Test func wrongPasswordOrDamagedFileChangesNothing() async throws {
        let m = manager("a")
        let entry = BackupIndex.Entry(item: .init(kind: .settings), detail: "")
        _ = try await m.exportBackup([entry], to: file, password: password)
        let index = try await m.readBackup(file, password: password)
        await #expect(throws: BackupProblem.wrongPassword) { try await m.readBackup(file, password: "yanlış parola") }
        m.settings.values.theme = .dark
        var raw = try Data(contentsOf: file)
        raw[raw.count - 40] ^= 0xFF
        try raw.write(to: file)
        await #expect(throws: BackupProblem.self) { try await m.importBackup(file, password: password, index: index, items: [entry.item], targets: [:]) }
        #expect(m.settings.values.theme == .dark && !m.isBackupBusy)
        try Data("merhaba".utf8).write(to: file)
        await #expect(throws: BackupProblem.notBackup) { try await m.readBackup(file, password: password) }
    }

    @Test func refusedTouchIDWritesNoFile() async throws {
        let key = MemoryKey(), m = manager("a", key: key)
        try await m.claude.save("sk-ant-ortak-1", for: nil)
        key.refuses = true
        await #expect(throws: PasswordProblem.self) {
            try await m.exportBackup([.init(item: .init(kind: .claude), detail: "")], to: file, password: password)
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func unsafePathsAreRejected() async throws {
        #expect(BackupFile.isSafe("profil/x/sohbetler/a.json"))
        for path in ["", "/etc/x", "a/../b", "a//b", ".gizli", "a/"] { #expect(!BackupFile.isSafe(path)) }
        try await BackupFile.write([.init(path: "../kacak", source: .data(Data("x".utf8)))], to: file, password: password)
        await #expect(throws: BackupProblem.damaged) {
            try await BackupFile.extract(file, password: password, to: dir.appending(path: "hedef"), wants: { _ in true }, inMemory: { _ in false })
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "kacak").path))
    }

    @Test func largeAndEmptyFilesSurvive() async throws {
        let big = Data((0..<3_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), source = dir.appending(path: "buyuk")
        try big.write(to: source)
        try await BackupFile.write([.init(path: "bos", source: .data(Data())), .init(path: "x/buyuk", source: .file(source))], to: file, password: password)
        let out = dir.appending(path: "hedef")
        let kept = try await BackupFile.extract(file, password: password, to: out, wants: { _ in true }, inMemory: { $0 == "bos" })
        #expect(kept == ["bos": Data()])
        #expect(try Data(contentsOf: out.appending(path: "x/buyuk")) == big)
    }

    @Test func newerBackupIsRefused() {
        #expect(throws: BackupProblem.tooNew) { try BackupIndex.decode(Data(#"{"version":99,"entries":[{"item":{"kind":"yepyeni"}}]}"#.utf8)) }
    }
}
