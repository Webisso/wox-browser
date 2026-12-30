import AppKit
import SwiftUI
import Testing
import WebKit
@testable import WoxBrowser

/// Siteleri uygulama olarak yükleme.
@Suite(.timeLimit(.minutes(1))) struct WebAppTests {
    let page = URL(string: "https://ornek.com/uygulama/giris?a=1")!

    private func manifest(_ json: String, details: [String: Any] = [:], at: String = "https://cdn.ornek.com/m/site.webmanifest") -> WebAppManifest {
        WebAppManifest.parse(json: try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], at: URL(string: at), page: page, details: details)
    }

    @Test func readsManifest() {
        let m = manifest("""
            {"name":"Örnek Uzun Ad","short_name":"Örnek","start_url":"/uygulama/?kaynak=pwa","scope":"/uygulama/","theme_color":"#112233",
             "icons":[{"src":"k.png","sizes":"192x192"},{"src":"m.png","sizes":"512x512","purpose":"maskable"},{"src":"b.png","sizes":"512x512"},{"src":"t.png","sizes":"512x512","purpose":"monochrome"}]}
            """, at: "https://ornek.com/m/site.webmanifest")
        #expect(m.name == "Örnek" && m.colorHex == "#112233")
        #expect(m.start.absoluteString == "https://ornek.com/uygulama/?kaynak=pwa" && m.scope.absoluteString == "https://ornek.com/uygulama/")
        #expect(m.icons.map(\.lastPathComponent) == ["b.png", "m.png", "k.png"])
    }

    @Test func badOrMissingManifestFallsBack() {
        // Başka siteye giden başlangıç adresi kabul edilmez.
        let m = manifest(#"{"start_url":"https://kotu.com/","scope":"https://kotu.com/","theme_color":"red"}"#, details: ["title": "Sayfa", "icons": ["https://ornek.com/i.png"]])
        #expect(m.start == page && m.scope.absoluteString == "https://ornek.com/" && m.colorHex == nil)
        #expect(m.name == "Sayfa" && m.icons.count == 1)
        #expect(manifest("{}").name == "ornek.com")
    }

    private func info(_ start: URL, scope: URL) -> WebAppInfo {
        WebAppInfo(id: "a", name: "Örnek", start: start, scope: scope, folder: "/tmp/yok", browserID: "yok.tarayici")
    }

    @Test func scope() {
        let i = info(page, scope: URL(string: "https://ornek.com/uygulama/")!)
        #expect(i.contains(page) && i.contains(URL(string: "https://ORNEK.com/uygulama/b")!))
        for other in ["https://ornek.com/baska", "https://ornek.com/uygulamalar", "http://ornek.com/uygulama/", "https://ornek.com.kotu.com/uygulama/", "https://ornek.com:8443/uygulama/"] {
            #expect(!i.contains(URL(string: other)!), "\(other)")
        }
        #expect(info(page, scope: URL(string: "https://ornek.com/")!).contains(URL(string: "https://ornek.com")!))
    }

    /// Gerçek tarayıcı yerine küçük bir programdan üretir.
    private func store(version: String = "9", root: URL = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")) throws -> WebAppStore {
        let app = root.appending(path: "Kalip-\(version).app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try Data(contentsOf: URL(filePath: "/usr/bin/true")).write(to: app.appending(path: "Contents/MacOS/Program"))
        let plist: [String: Any] = ["CFBundleIdentifier": "deneme.tarayici", "CFBundleExecutable": "Program", "CFBundleVersion": version, "CFBundlePackageType": "APPL"]
        try (plist as NSDictionary).write(to: app.appending(path: "Contents/Info.plist"))
        return WebAppStore(root: root, template: try #require(Bundle(url: app)))
    }

    private func isSigned(_ url: URL) throws -> Bool {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/codesign")
        p.arguments = ["--verify", "--strict", url.path]
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    @Test func createsAndUpdatesApp() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")
        let s = try store(root: root), m = manifest(#"{"short_name":"A/B: Deneme"}"#)
        let icon = WebAppIcon.draw(nil, name: "A", colorHex: "#112233")
        let cookie = HTTPCookie(properties: [.name: "o", .value: "1", .domain: ".ornek.com", .path: "/"])!
        let app = try await s.create(m, name: m.name, icon: icon, cookies: [cookie])
        #expect(app.url.lastPathComponent == "A-B- Deneme.app" && app.info.bundleID == "deneme.tarayici.webapp.\(app.id)")
        #expect(app.url.path.contains(root.lastPathComponent), "deneme klasörü gerçek Uygulamalar'a yazmamalı")
        #expect(try isSigned(app.url))
        #expect(NSImage(contentsOf: app.url.appending(path: "Contents/Resources/AppIcon.icns"))?.representations.count ?? 0 >= 5)
        #expect(Bundle(url: app.url)?.object(forInfoDictionaryKey: WebAppInfo.plistKey).flatMap { WebAppInfo.read($0) } == app.info)

        // Oturum yalnızca kullanıcının okuyabildiği dosyada bekler, okununca silinir.
        let file = URL(filePath: app.info.folder).appending(path: "cerezler")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        let data = WKWebsiteDataStore.nonPersistent()
        await WebAppDelegate.importCookies(file, to: data)
        #expect(await data.httpCookieStore.allCookies().map(\.name) == ["o"])
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let second = try await s.create(m, name: m.name, icon: icon)
        #expect(second.url.lastPathComponent == "A-B- Deneme 2.app" && s.apps.count == 2)
        #expect(s.app(for: page) != nil && s.app(for: URL(string: "https://baska.com")) == nil)

        let newer = try store(version: "10", root: root)
        #expect(newer.apps.map(\.version) == ["9", "9"])
        await newer.updateOutdated()
        #expect(newer.apps.map(\.version) == ["10", "10"] && Set(newer.apps.map(\.id)) == Set(s.apps.map(\.id)))
        #expect(try isSigned(app.url))
    }

    @Test func iconShapes() throws {
        func picture(_ inset: CGFloat) -> NSImage {
            NSImage(size: NSSize(width: 100, height: 100), flipped: false) { r in NSColor.red.setFill(); r.insetBy(dx: inset, dy: inset).fill(); return true }
        }
        #expect(WebAppIcon.fillsEdges(picture(0)) && !WebAppIcon.fillsEdges(picture(20)))
        let rep = NSBitmapImageRep(cgImage: WebAppIcon.draw(picture(0), name: "a", colorHex: nil))
        #expect(rep.colorAt(x: 5, y: 5)?.alphaComponent == 0 && rep.colorAt(x: 512, y: 512)?.alphaComponent == 1)
    }

    @Test func cookiesOfSiteOnly() async throws {
        let data = WKWebsiteDataStore.nonPersistent()
        for d in [".ornek.com.tr", "giris.ornek.com.tr", "baska.com.tr", "kotuornek.com.tr"] {
            await data.httpCookieStore.setCookie(HTTPCookie(properties: [.name: d, .value: "1", .domain: d, .path: "/"])!)
        }
        let found = await WebAppStore.cookies(for: URL(string: "https://www.ornek.com.tr")!, in: data)
        #expect(Set(found.map(\.name)) == [".ornek.com.tr", "giris.ornek.com.tr"])
    }

    @Test func installButtonAndSitePrompt() async throws {
        let s = try store()
        var asked: [String] = [], started: [URL] = []
        s.ask = { m, _, _ in asked.append(m.name); return asked.count == 1 ? nil : m.name }
        s.start = { started.append($0) }
        let server = try await PageServer(["/": "<title>Site</title><link rel=manifest href=/m.json><script>addEventListener('beforeinstallprompt', e => { e.prompt().catch(x => { window.r = x.name; document.title = 'Hazır' }) })</script>",
                                           "/m.json": "{}", "/bos": "<title>Boş</title>"])
        let b = Browser(webApps: s), t = b.active
        t.load(server["/"])
        try await eventually("hazır") { t.title == "Hazır" && t.isInstallable }
        // Tıklama olmadan site soru açtıramaz.
        let refused = try await t.webView!.evaluateJavaScript("r") as? String
        #expect(refused == "NotAllowedError" && asked.isEmpty)

        #expect(await s.install(from: b) == false)
        #expect(asked == ["Hazır"])
        #expect(s.apps.isEmpty && started.isEmpty)
        #expect(await s.install(from: b))
        #expect(s.apps.count == 1 && started == [s.apps[0].url] && s.app(for: t.url) != nil)
        t.load(server["/bos"])
        try await eventually("boş") { t.title == "Boş" && !t.isLoading }
        #expect(!t.isInstallable)
    }

    @Test func runsAsApp() async throws {
        let server = try await PageServer(["/": "<title>Uyg</title><a id=i target=_blank href=/iki>i</a><a id=d target=_blank href='http://localhost:1/'>d</a>", "/iki": "<title>İki</title>"])
        let i = info(server["/"], scope: server["/"])
        let b = WebAppDelegate.makeBrowser(i, settings: AppSettings(), folder: nil, configuration: WebEngine.makeConfiguration(store: .nonPersistent()))
        let t = b.active
        try await eventually("açıldı") { t.title == "Uyg" && !t.isLoading }
        let mode = try await t.webView!.evaluateJavaScript("[matchMedia('(display-mode: standalone)').matches, matchMedia('(display-mode: browser)').matches, navigator.standalone, matchMedia('(display-mode: standalone) and (min-width: 5000px)').matches].join()") as? String
        #expect(mode == "true,false,true,false")
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: WebAppView(info: i, browser: b).environment(b))
        w.layoutIfNeeded()
        #expect(find(WKWebView.self, in: w.contentView) === t.webView)
        t.webView!.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        _ = try await t.webView!.evaluateJavaScript("document.getElementById('i').click(); 0")
        try await eventually("kendi sayfası içeride") { b.tabs.count == 2 && b.active.title == "İki" }
        b.close(b.active, remembers: false)
        #expect(b.active === t)
    }
}
