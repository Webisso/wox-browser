import AppKit
import Testing
import WebKit
@testable import WoxBrowser

/// Site izinleri: konum, bildirim, kamera ve mikrofon.
@Suite(.timeLimit(.minutes(1))) struct PermissionTests {
    typealias File = JSONFile<[String: [SitePermission: SitePermissions.Decision]]>

    /// Gerçek konum servisi ve bildirim merkezi yerine geçer.
    final class Desk {
        let store: SitePermissions
        var shown: [SiteNotice] = [], withdrawn: [String] = []
        var systemAllowsNotices = true
        /// Açık konum akışları; `move` hepsine yeni konum gönderir.
        var feeds: [UUID: AsyncStream<LocationUpdate>.Continuation] = [:]
        var first: LocationUpdate? = .fix(LocationFix(latitude: 41.01, longitude: 28.97, accuracy: 25))

        init(file: File? = nil) {
            store = SitePermissions(file: file)
            store.locate = { [weak self] _ in
                let (stream, feed) = AsyncStream.makeStream(of: LocationUpdate.self)
                let id = UUID()
                self?.feeds[id] = feed
                feed.onTermination = { _ in Task { @MainActor in self?.feeds[id] = nil } }
                if let first = self?.first { feed.yield(first) }
                return stream
            }
            store.canNotify = { [weak self] in self?.systemAllowsNotices ?? false }
            store.notify = { [weak self] notice, _ in
                guard let self, systemAllowsNotices else { return false }
                shown.append(notice)
                return true
            }
            store.withdraw = { [weak self] in self?.withdrawn.append($0) }
        }

        func move(to latitude: Double) { feeds.values.forEach { $0.yield(.fix(LocationFix(latitude: latitude, longitude: 29, accuracy: 10))) } }
    }

    private static let locate = "navigator.geolocation.getCurrentPosition(p => document.title = 'konum ' + p.coords.latitude + ' ' + (p instanceof GeolocationPosition), e => document.title = 'hata ' + e.code + ' ' + (e.code === e.PERMISSION_DENIED))"

    private func open(_ desk: Desk, _ pages: [String: String] = ["/": "<title>Giriş</title>"], title: String = "Giriş") async throws -> (Browser, PageServer) {
        let server = try await PageServer(pages)
        let b = Browser(permissions: desk.store)
        b.active.load(server["/"])
        try await eventually("sayfa") { b.active.title == title && !b.active.isLoading }
        return (b, server)
    }

    private func run(_ js: String, _ tab: Tab) async throws { _ = try await tab.webView!.evaluateJavaScript(js + "; 0") }

    private func value(_ js: String, _ tab: Tab) async throws -> String {
        String(describing: try await tab.webView!.callAsyncJavaScript(js, contentWorld: .page) ?? "nil")
    }

    private func site(_ server: PageServer) -> String { "127.0.0.1:\(server["/"].port!)" }

    // MARK: Konum

    @Test func locationAsksOnceAndRemembers() async throws {
        let file = File(url: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)/izin.json"))
        let desk = Desk(file: file)
        let (b, server) = try await open(desk)
        let tab = b.active, access = tab.access
        #expect(try await value("return (await navigator.permissions.query({ name: 'geolocation' })).state", tab) == "prompt")
        try await run(Self.locate, tab)
        try await eventually("soru") { access.prompt != nil }
        let prompt = try #require(access.prompt)
        #expect(prompt.kinds == [.location] && prompt.origin.name == site(server) && prompt.origin.canRemember)
        #expect(tab.title == "Giriş" && desk.feeds.isEmpty)      // yanıt gelmeden konuma bakılmaz
        access.answer(prompt, .allow)
        try await eventually("konum") { tab.title == "konum 41.01 true" }
        #expect(access.prompt == nil && desk.store.saved == [site(server): [.location: .allow]])
        #expect(File(url: file.url).load() == [site(server): [.location: .allow]])
        try await eventually("akış kapandı") { desk.feeds.isEmpty }

        // İkinci istekte ve yenilenen sayfada sorulmaz.
        desk.first = .fix(LocationFix(latitude: 39.9, longitude: 32.8, accuracy: 5))
        tab.reload()
        try await eventually("yenilendi") { tab.title == "Giriş" && !tab.isLoading }
        try await run(Self.locate, tab)
        try await eventually("sormadan") { tab.title == "konum 39.9 true" }
        #expect(access.prompt == nil)
        #expect(try await value("const s = await navigator.permissions.query({ name: 'geolocation' }); return s.state + ' ' + (s instanceof PermissionStatus)", tab) == "granted true")
    }

    @Test func locationBlockedAndDismissed() async throws {
        let desk = Desk()
        let (b, server) = try await open(desk)
        let tab = b.active, access = tab.access
        // Yanıtlamadan kapatmak kaydedilmez ama sayfa yenilenene kadar yeniden de sorulmaz.
        try await run(Self.locate, tab)
        try await eventually("soru") { access.prompt != nil }
        access.answer(access.prompt!, nil)
        try await eventually("reddedildi") { tab.title == "hata 1 true" }
        #expect(desk.store.saved.isEmpty)
        try await run("document.title = 'Giriş'; " + Self.locate, tab)
        try await eventually("yine reddedildi") { tab.title == "hata 1 true" }
        #expect(access.prompt == nil)

        tab.reload()
        try await eventually("yenilendi") { tab.title == "Giriş" && !tab.isLoading }
        try await run(Self.locate, tab)
        try await eventually("yeniden soruldu") { access.prompt != nil }
        access.answer(access.prompt!, .block)
        try await eventually("engellendi") { tab.title == "hata 1 true" }
        #expect(desk.store.saved == [site(server): [.location: .block]] && desk.feeds.isEmpty)
        tab.reload()
        try await eventually("yenilendi") { tab.title == "Giriş" && !tab.isLoading }
        try await run(Self.locate, tab)
        try await eventually("sormadan engellendi") { tab.title == "hata 1 true" }
        #expect(access.prompt == nil)
        #expect(try await value("return (await navigator.permissions.query({ name: 'geolocation' })).state", tab) == "denied")
    }

    @Test func watchingFollowsUntilCleared() async throws {
        let desk = Desk()
        let (b, server) = try await open(desk)
        let tab = b.active
        desk.store.set(.allow, .location, for: site(server))
        try await run("window.seen = []; window.w = navigator.geolocation.watchPosition(p => { seen.push(p.coords.latitude); document.title = seen.join(',') })", tab)
        try await eventually("ilk konum") { tab.title == "41.01" }
        #expect(tab.access.isWatching)
        desk.move(to: 41.5)
        try await eventually("ikinci konum") { tab.title == "41.01,41.5" }
        // İzin geri alınınca akış kesilir.
        try await run("navigator.geolocation.clearWatch(w)", tab)
        try await eventually("izleme bitti") { !tab.access.isWatching && desk.feeds.isEmpty }
        desk.move(to: 42)
        try await Task.sleep(for: .milliseconds(200))
        #expect(tab.title == "41.01,41.5")

        // Sayfa değişince de biter.
        try await run("navigator.geolocation.watchPosition(p => document.title = 'yeni ' + p.coords.latitude)", tab)
        try await eventually("yeniden izleniyor") { tab.title == "yeni 41.01" && tab.access.isWatching }
        tab.reload()
        try await eventually("sayfa değişti") { !tab.access.isWatching && desk.feeds.isEmpty }
    }

    @Test func systemLocationOffIsExplained() async throws {
        let desk = Desk()
        desk.first = .systemDenied
        let (b, server) = try await open(desk)
        desk.store.set(.allow, .location, for: site(server))
        try await run(Self.locate, b.active)
        try await eventually("hata") { b.active.title == "hata 1 true" }
        #expect(b.message?.contains("Konum Servisleri") == true)
    }

    @Test func timeoutStartsAfterTheAnswer() async throws {
        let desk = Desk()
        desk.first = nil      // konum hiç gelmiyor
        let (b, _) = try await open(desk)
        let tab = b.active
        try await run("navigator.geolocation.getCurrentPosition(() => document.title = 'konum', e => document.title = 'hata ' + e.code, { timeout: 300 })", tab)
        try await eventually("soru") { tab.access.prompt != nil }
        try await Task.sleep(for: .milliseconds(500))
        #expect(tab.title == "Giriş")       // kullanıcı düşünürken süre dolmaz
        tab.access.answer(tab.access.prompt!, .allow)
        try await eventually("zaman aşımı") { tab.title == "hata 3" }
    }

    // MARK: Bildirimler

    @Test func notificationsAskShowAndClick() async throws {
        let desk = Desk()
        let (b, server) = try await open(desk)
        let tab = b.active, access = tab.access
        #expect(try await value("return Notification.permission", tab) == "default")
        try await run("Notification.requestPermission().then(p => document.title = 'izin ' + p)", tab)
        try await eventually("soru") { access.prompt != nil }
        #expect(access.prompt?.kinds == [.notifications])
        access.answer(access.prompt!, .allow)
        try await eventually("izin") { tab.title == "izin granted" }
        #expect(desk.store.saved == [site(server): [.notifications: .allow]])
        #expect(try await value("return Notification.permission + ' ' + (await navigator.permissions.query({ name: 'notifications' })).state", tab) == "granted granted")

        try await run("""
            window.log = [];
            window.n = new Notification('Merhaba', { body: 'Yeni mesajın var', tag: 'sohbet' });
            for (const t of ['show', 'click', 'close', 'error']) n.addEventListener(t, () => { log.push(t); document.title = log.join(',') });
            n.onclick = e => { log.push('onclick ' + (e.target === n)); document.title = log.join(',') }
            """, tab)
        try await eventually("gösterildi") { desk.shown.count == 1 && tab.title == "show" }
        let notice = desk.shown[0]
        #expect(notice.title == "Merhaba" && notice.body == "Yeni mesajın var" && notice.site == site(server) && notice.id == "\(site(server))#sohbet")

        // Tıklanınca arkadaki sekme öne gelir, sayfa haber alır.
        let other = b.newTab()
        #expect(b.active === other)
        access.noticeClicked(notice.id)
        #expect(b.active === tab)
        try await eventually("tıklama") { tab.title == "show,onclick true,click" }
        try await run("n.close()", tab)
        try await eventually("kapandı") { desk.withdrawn == [notice.id] && tab.title == "show,onclick true,click,close" }

        // Sayfadan çağrılan service worker bildirimi de gösterilir.
        _ = try await value("await ServiceWorkerRegistration.prototype.showNotification.call({}, 'İkinci', { body: 'b' })", tab)
        try await eventually("ikinci") { desk.shown.map(\.title) == ["Merhaba", "İkinci"] }
    }

    @Test func blockedNotificationsNeverShow() async throws {
        let desk = Desk()
        let (b, server) = try await open(desk)
        let tab = b.active
        desk.store.set(.block, .notifications, for: site(server))
        #expect(try await value("return Notification.permission + ' ' + await Notification.requestPermission()", tab) == "denied denied")
        try await run("new Notification('x').onerror = () => document.title = 'hata'", tab)
        try await eventually("hata") { tab.title == "hata" }
        #expect(desk.shown.isEmpty && tab.access.prompt == nil)

        // Site izinli ama macOS izin vermiyorsa nedeni söylenir.
        desk.store.set(.allow, .notifications, for: site(server))
        desk.systemAllowsNotices = false
        try await run("document.title = 'Giriş'; new Notification('x').onerror = () => document.title = 'hata'", tab)
        try await eventually("hata") { tab.title == "hata" }
        #expect(desk.shown.isEmpty && b.message?.contains("Bildirimler") == true)
    }

    @Test func askingNeedsAClickAndAllowedSitesStayAwake() async throws {
        let desk = Desk()
        // Sayfa kendi kendine (kullanıcı bir şeye basmadan) bildirim izni soramaz.
        let (b, server) = try await open(desk, ["/": "<title>Giriş</title><script>addEventListener('load', () => Notification.requestPermission().then(p => document.title = 'kendiliğinden ' + p))</script>"],
                                         title: "kendiliğinden default")
        let tab = b.active
        #expect(tab.access.prompt == nil && !tab.access.canNotify)

        // Bildirim izni olan site arka planda uyutulmaz; izni olmayan uyur.
        let other = b.newTab()
        tab.lastUsed = .now - 61
        b.sleepIdleTabs(after: 60)
        try await eventually("uyudu") { tab.webView == nil }
        desk.store.set(.allow, .notifications, for: site(server))
        b.select(tab)
        try await eventually("uyandı") { tab.title == "kendiliğinden granted" && !tab.isLoading }
        b.select(other)
        tab.lastUsed = .now - 61
        b.sleepIdleTabs(after: 60)
        try await Task.sleep(for: .milliseconds(400))
        #expect(tab.webView != nil && tab.access.canNotify)
    }

    // MARK: Kamera ve mikrofon

    @Test func cameraAndMicrophoneAskTogether() async throws {
        let desk = Desk()
        let (b, server) = try await open(desk)
        let tab = b.active, access = tab.access
        let origin = try #require(SiteOrigin(server["/"]))
        async let both = access.decide([.camera, .microphone], for: origin)
        try await eventually("soru") { access.prompt != nil }
        #expect(access.prompt?.kinds == [.camera, .microphone] && SitePermission.wish(access.prompt!.kinds) == "kameranı ve mikrofonunu kullanmak")
        access.answer(access.prompt!, .allow)
        #expect(await both == .allow)
        #expect(desk.store.saved == [site(server): [.camera: .allow, .microphone: .allow]])
        #expect(await access.decide([.camera], for: origin) == .allow && access.prompt == nil)

        // Biri engelliyse birlikte istek sormadan reddedilir; engelli olmayan tek başına sorulur.
        b.setPermission(.block, .microphone, for: site(server))
        #expect(await access.decide([.camera, .microphone], for: origin) == .block && access.prompt == nil)
        b.setPermission(nil, .camera, for: site(server))
        async let camera = access.decide([.camera], for: origin)
        try await eventually("kamera sorusu") { access.prompt?.kinds == [.camera] }
        // Sayfa değişirse soru kapanır, karar kaydedilmez.
        tab.reload()
        #expect(await camera == nil)
        #expect(desk.store.saved == [site(server): [.microphone: .block]])
    }

    // MARK: Kimin adına?

    @Test func embeddedSitesNeedThePagesConsent() async throws {
        let desk = Desk()
        let html = "<title>İç</title><script>addEventListener('message', e => { if (e.data === 'konum') navigator.geolocation.getCurrentPosition(p => parent.postMessage('konum ' + p.coords.latitude, '*'), x => parent.postMessage('hata ' + x.code, '*')); else parent.postMessage('bildirim ' + Notification.permission, '*') })</script>"
        let inner = try await PageServer(["/": html])
        let trusted = try await PageServer(["/": html])
        let frames = "<script>addEventListener('message', e => document.title = e.data)</script><iframe id=a src='\(inner["/"])'></iframe><iframe id=b allow='geolocation' src='\(trusted["/"])'></iframe>"
        let (b, server) = try await open(desk, ["/": "<title>Giriş</title>\(frames)"])
        let tab = b.active
        desk.store.set(.allow, .notifications, for: site(inner))
        try await eventually("çerçeveler") { try await value("return [...document.querySelectorAll('iframe')].every(f => f.contentWindow.length === 0) && document.readyState", tab) == "complete" }
        // Gömülü başka site bildirim gönderemez, izinsiz konum da alamaz.
        try await run("a.contentWindow.postMessage('bildirim', '*')", tab)
        try await eventually("bildirim") { tab.title == "bildirim denied" }
        desk.store.set(.allow, .location, for: site(inner))
        try await run("a.contentWindow.postMessage('konum', '*')", tab)
        try await eventually("konum yok") { tab.title == "hata 1" }
        #expect(tab.access.prompt == nil)
        // Sayfa izin verdiyse soru sayfanın adına sorulur.
        desk.store.saved = [:]
        try await run("b.contentWindow.postMessage('konum', '*')", tab)
        try await eventually("soru") { tab.access.prompt != nil }
        #expect(tab.access.prompt?.origin.name == site(server))
        tab.access.answer(tab.access.prompt!, .allow)
        try await eventually("konum") { tab.title == "konum 41.01" }
        #expect(desk.store.saved == [site(server): [.location: .allow]])
    }

    @Test func filePagesAreNotRemembered() async throws {
        let desk = Desk()
        let site = try Site(["a.html": "<title>Giriş</title>"])
        let b = Browser(permissions: desk.store), tab = b.active
        tab.load(site["a.html"])
        try await eventually("sayfa") { tab.title == "Giriş" && !tab.isLoading }
        try await run(Self.locate, tab)
        try await eventually("soru") { tab.access.prompt != nil }
        #expect(tab.access.prompt?.origin.name == "Bu sayfa" && tab.access.prompt?.origin.canRemember == false)
        tab.access.answer(tab.access.prompt!, .allow)
        try await eventually("konum") { tab.title == "konum 41.01 true" }
        // Karar o sayfa açıkken geçerli, kaydedilmez.
        try await run("document.title = 'Giriş'; " + Self.locate, tab)
        try await eventually("sormadan") { tab.title == "konum 41.01 true" }
        #expect(desk.store.saved.isEmpty && tab.access.prompt == nil)
        tab.reload()
        try await eventually("yenilendi") { tab.title == "Giriş" && !tab.isLoading }
        try await run(Self.locate, tab)
        try await eventually("yeniden soruldu") { tab.access.prompt != nil }
    }

    // MARK: Saklama

    @Test func temporaryWindowsKeepNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")
        let m = ProfileManager(root: root, vault: MemoryVault(), wiroVault: MemoryVault())
        let temp = m.browser(for: m.addTemporary().id), normal = m.browser(for: Profile.firstID)
        #expect(temp.isTemporary && temp.permissions !== m.sitePermissions && normal.permissions === m.sitePermissions)
        let server = try await PageServer(["/": "<title>Giriş</title>"])
        temp.active.load(server["/"])
        try await eventually("sayfa") { temp.active.title == "Giriş" && !temp.active.isLoading }
        try await run(Self.locate, temp.active)
        try await eventually("soru") { temp.active.access.prompt != nil }
        temp.active.access.answer(temp.active.access.prompt!, .block)
        // Karar pencere açıkken geçerli, diske ve öbür pencerelere geçmez.
        #expect(temp.permissions.decision(.location, for: site(server)) == .block)
        #expect(m.sitePermissions.saved.isEmpty && !FileManager.default.fileExists(atPath: root.appending(path: "site-izinleri.json").path))
        m.sitePermissions.set(.allow, .camera, for: "ornek.com")
        #expect(File(url: root.appending(path: "site-izinleri.json")).load() == ["ornek.com": [.camera: .allow]])
    }

    @Test func storeAndOrigins() {
        let store = SitePermissions()
        store.set(.allow, .location, for: "a.com")
        store.set(.block, .camera, for: "a.com")
        store.set(nil, .location, for: "a.com")
        #expect(store.saved == ["a.com": [.camera: .block]])
        store.set(nil, .camera, for: "a.com")
        #expect(store.saved.isEmpty)      // boş kalan site listeden düşer

        func o(_ s: String) -> SiteOrigin { SiteOrigin(URL(string: s))! }
        #expect(o("https://Ornek.com/yol").key == "ornek.com" && o("https://ornek.com:8443").key == "ornek.com:8443" && o("http://localhost:3000").key == "localhost:3000")
        #expect(o("https://a.com").canRemember && o("http://localhost:3000").canRemember && o("http://127.0.0.1").canAsk)
        // Şifresiz sitelere izin verilmez; dosyadan açılan sayfaya sorulur ama hatırlanmaz.
        #expect(!o("http://a.com").canAsk && !o("data:text/html,x").canAsk && o("file:///a.html").canAsk && !o("file:///a.html").canRemember)
        #expect(SiteOrigin(scheme: "https", host: "a.com", port: 443) == SiteOrigin(scheme: "https", host: "a.com", port: 0))
    }
}
