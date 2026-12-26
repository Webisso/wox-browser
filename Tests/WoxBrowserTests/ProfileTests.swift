import AppKit
import SwiftUI
import WebKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct ProfileTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")

    /// Boş kalan depolar da diskten kalkana kadar bekler.
    private func cleanUp(_ m: ProfileManager) async throws {
        try await eventually("depolar kaldırıldı") { await m.removeLeftoverStores(); return m.toRemove.isEmpty }
    }

    @Test func profilesDoNotShareSiteData() async throws {
        let m = ProfileManager(root: root)
        try await checkIsolation(m)
        try await cleanUp(m)
    }

    private func checkIsolation(_ m: ProfileManager) async throws {
        let p1 = m.add(name: "İş"), p2 = m.add(name: "Ev")
        let a = m.browser(for: p1.id), b = m.browser(for: p2.id)
        #expect(a.configuration.websiteDataStore !== b.configuration.websiteDataStore)
        #expect(a.configuration.websiteDataStore.isPersistent)

        // Gerçek sayfada çerez, localStorage ve IndexedDB yaz.
        let origin = URL(string: "https://example.com/")!
        func page(_ br: Browser) async throws -> WKWebView {
            let w = WebEngine.makeWebView(configuration: br.configuration)
            w.loadHTMLString("<title>hazır</title>", baseURL: origin)
            try await eventually("sayfa") { w.title == "hazır" && !w.isLoading }
            return w
        }
        let read = """
            const dbs = (await indexedDB.databases()).length;
            return [document.cookie, localStorage.getItem('gizli') ?? '', String(dbs)].join('|')
            """
        var wa: WKWebView! = try await page(a), wb: WKWebView! = try await page(b)
        _ = try await wa.callAsyncJavaScript("""
            document.cookie='oturum=ali; max-age=9999'; localStorage.setItem('gizli','42');
            await new Promise((ok,no)=>{const r=indexedDB.open('db');r.onsuccess=()=>{r.result.close();ok()};r.onerror=no}); return 1
            """, contentWorld: .page)
        #expect(try await wa.callAsyncJavaScript(read, contentWorld: .page) as? String == "oturum=ali|42|1")
        #expect(try await wb.callAsyncJavaScript(read, contentWorld: .page) as? String == "||0")
        let cookies = await b.configuration.websiteDataStore.httpCookieStore.allCookies()
        #expect(cookies.isEmpty)

        // Sekmeler ve yer işaretleri de ayrı.
        a.bookmarks.add(.link("A", origin)); a.newTab()
        #expect(b.bookmarks.items.isEmpty && b.tabs.count == 1)
        // Profil silinince site verisi, sayfa hâlâ bellekteyken bile gitmeli.
        await m.delete(p1.id)
        #expect(await a.configuration.websiteDataStore.httpCookieStore.allCookies().isEmpty)
        #expect(await a.configuration.websiteDataStore.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).isEmpty)
        await m.delete(p2.id)
        #expect(m.profiles.count == 1)
        wa = nil; wb = nil
    }

    @Test func oldFilesMoveIntoFirstProfile() throws {
        try JSONFile(url: root.appending(path: "oturum.json")).save(
            Session(tabs: [.init(url: nil, title: ""), .init(url: URL(string: "https://example.com"), title: "Eski")], activeIndex: 0))
        try JSONFile(url: root.appending(path: "yer-isaretleri.json")).save([Bookmark.folder("K")])
        let m = ProfileManager(root: root)
        let b = m.browser(for: Profile.firstID)
        #expect(m.profiles.map(\.id) == [Profile.firstID])
        #expect(b.tabs.map(\.title) == ["", "Eski"] && b.bookmarks.items.map(\.title) == ["K"])
        #expect(b.tabs[1].isSleeping)
    }

    @Test func profileListPersistsAndRecovers() async throws {
        let m = try checkRecovery()
        await m.delete(m.profiles[1].id)
        try await cleanUp(m)
    }

    private func checkRecovery() throws -> ProfileManager {
        let m = ProfileManager(root: root)
        var p = m.add(name: "İş"); p.name = "Ofis"; p.colorHex = "#123456"; m.update(p)
        m.browser(for: p.id).bookmarks.add(.folder("Önemli"))
        #expect(ProfileManager(root: root).profiles == m.profiles)
        // Liste bozulsa da profilin klasörü kaybolmaz.
        try Data("{".utf8).write(to: root.appending(path: "profiller.json"))
        let r = ProfileManager(root: root)
        #expect(r.profiles.map(\.id) == [Profile.firstID, p.id])
        #expect(r.browser(for: p.id).bookmarks.items.first?.title == "Önemli")
        return r
    }

    /// Geçici pencereler diske bir şey yazmaz, birbirinden de ayrıdır.
    @Test func temporaryWindowLeavesNothing() async throws {
        let m = ProfileManager(root: root)
        let before = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
        let p1 = m.addTemporary(), p2 = m.addTemporary()
        let a = m.browser(for: p1.id), b = m.browser(for: p2.id)
        #expect(!a.configuration.websiteDataStore.isPersistent && a.isTemporary)
        #expect(a.configuration.websiteDataStore !== b.configuration.websiteDataStore)
        a.active.load(URL(string: "https://example.com")!)
        BookmarkEditor.addPage(of: a); a.zoom(1); a.saveSession()
        #expect(a.bookmarks.items.isEmpty)
        #expect(m.profiles.map(\.id) == [Profile.firstID] && m.profile(p1.id) != nil)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted() == before)
    }

    @Test func lastProfileCannotBeDeleted() async {
        let m = ProfileManager(root: root)
        await m.delete(Profile.firstID)
        #expect(m.profiles.count == 1)
    }
}

@Suite(.timeLimit(.minutes(1))) struct SettingsTests {
    @Test func persistsAndToleratesUnknown() throws {
        let file = JSONFile<Preferences>(url: try Site([:])["ayarlar.json"])
        let s = AppSettings(file: file)
        s.values.barStyle = .icon; s.values.barPlaces = [.sites]
        #expect(AppSettings(file: file).values == s.values)
        try Data(#"{"theme":"mor","barStyle":"text","yeniAlan":1}"#.utf8).write(to: file.url)
        let v = AppSettings(file: file).values
        #expect(v.theme == .system && v.barStyle == .text && v.sleepMinutes == 15 && v.barPlaces.count == 3)
        // Eski sürümde kapatılan çubuk kapalı kalır.
        try Data(#"{"showsBookmarkBar":false}"#.utf8).write(to: file.url)
        #expect(AppSettings(file: file).values.barPlaces.isEmpty)
    }

    @Test func searchEngineAndNewTabPage() throws {
        let site = try Site(["ev.html": "<title>Ev</title>"])
        let s = AppSettings(); s.values.searchEngine = .duckduckgo
        s.values.newTab = .custom; s.values.customPage = site["ev.html"].absoluteString
        let b = Browser(settings: s)
        #expect(b.active.url == site["ev.html"] && b.isOnlyFreshTab)
        #expect(b.newTab().url == site["ev.html"])
        #expect(AddressParser.url(for: "a b", engine: .duckduckgo)?.absoluteString == "https://duckduckgo.com/?q=a%20b")
    }

    @Test func launchWithoutRestore() throws {
        let file = JSONFile<Session>(url: try Site([:])["o.json"])
        try file.save(Session(tabs: [.init(url: URL(string: "https://example.com"), title: "X")], activeIndex: 0))
        let s = AppSettings(); s.values.launch = .newTab
        #expect(Browser(sessionFile: file, settings: s).active.url == nil)
    }

    @Test func barStylesAndFolderColor() throws {
        let b = Bookmark.link("Uzunca bir ad", URL(string: "https://example.com")!)
        let w = { BookmarkBar.width(of: b, style: $0) }
        #expect(w(.icon) == 30 && w(.icon) < w(.text) && w(.text) < w(.both))
        let file = JSONFile<[Bookmark]>(url: try Site([:])["y.json"])
        let s = BookmarkStore(file: file); let inner = Bookmark.folder("İç")
        s.add(.folder("Dış", [inner])); s.setColor(inner.id, .teal)
        #expect(BookmarkStore(file: file).items[0].children?[0].color == .teal)
    }

    @Test func colors() {
        #expect(Color(hex: "#1E3A5F")?.hex == "#1E3A5F" && Color(hex: "mavi") == nil)
        #expect(Color(hex: "#1E3A5F")!.needsLightText && !Color(hex: "#F5DEB8")!.needsLightText)
    }

    @Test func iconThumbnail() throws {
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="red"/></svg>"#.utf8)
        let png = try #require(FaviconStore.thumbnail(svg))
        #expect(NSBitmapImageRep(data: png)?.pixelsWide == 64)
        #expect(FaviconStore.thumbnail(Data("<html>".utf8)) == nil)
    }
}
