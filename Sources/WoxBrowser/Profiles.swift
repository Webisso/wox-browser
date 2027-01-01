import AppKit
import Observation
import SwiftUI
import WebKit

struct Profile: Codable, Identifiable, Hashable {
    /// İlk profil WebKit'in varsayılan deposunu kullanır; önceki sürümde açılan oturumlar korunur.
    static let firstID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let palette = ["#1E3A5F", "#3B2A5C", "#5C2A3E", "#1F4D3F", "#5A3A1C", "#BFD9F2", "#D9CCF0", "#F5CEDA", "#C9E8D5", "#F5DEB8"]

    var id = UUID()
    var name: String
    /// Pencerenin arka plan rengi; nil ise sistem rengi.
    var colorHex: String?
    /// Profil klasöründeki fotoğrafın adı; yoksa baş harfler gösterilir.
    var photo: String?

    var color: Color? { colorHex.flatMap(Color.init(hex:)) }

    /// Adın ilk iki sözcüğünün baş harfleri.
    var initials: String {
        name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map { String($0).uppercased(with: Locale(identifier: "tr")) }.joined()
    }
}

/// Profiller ve pencereleri. Her profil ayrı bir WebKit deposu (çerez, oturum, önbellek, site verisi)
/// ve ayrı bir klasör (sekmeler, yer işaretleri, ikonlar) kullanır.
@Observable
final class ProfileManager: NSObject, NSWindowDelegate {
    private struct Saved: Codable {
        var profiles: [Profile]
        var open: [Profile.ID]
        /// Silinmiş ama deposu henüz kaldırılamamış profiller.
        var toRemove: [Profile.ID]?
        /// Profillerin ikinci, üçüncü… pencereleri.
        var extras: [Extra]?
    }

    private struct Extra: Codable { let id: UUID, profile: Profile.ID }

    private(set) var profiles: [Profile] = []
    /// Geçici pencereler; hiçbir yere kaydedilmez.
    private var temporary: [Profile] = []
    /// Bir profilin ilk penceresinin kimliği profilinkidir; sekme ayırarak açılanlar `extras`'ta durur.
    private var currentWindow: UUID?
    private var browsers: [UUID: Browser] = [:]
    @ObservationIgnored private var extras: [Extra] = []
    /// Öndeki pencerenin profili.
    var currentID: Profile.ID? { currentWindow.map(owner) }
    let settings: AppSettings
    @ObservationIgnored let blocker: ContentBlocker
    @ObservationIgnored private var lastLook: PageLook?
    @ObservationIgnored private var aboutWindow: NSWindow?
    @ObservationIgnored private var photos: [String: NSImage] = [:]
    let localServers = LocalServers()
    /// Bağlantı bütün profillerde aynıdır.
    let speed: SpeedTest
    let updater: Updater
    let claude: ClaudeAccount
    let wiro: WiroAccount
    let widgets: WidgetData
    /// Şifrelerin kilidi bütün profillerde ortaktır; bir kez açmak yeter.
    let passwordLock: PasswordLock
    /// Sormadan uygulama açabilen siteler.
    let appLinks: AppLinks
    /// Uygulama olarak yüklenmiş siteler.
    let webApps: WebAppStore

    @ObservationIgnored private var openIDs: [Profile.ID] = []
    @ObservationIgnored private(set) var toRemove: [Profile.ID] = []
    @ObservationIgnored private var windows: [UUID: NSWindow] = [:]
    @ObservationIgnored let root: URL
    /// Yedek alınırken ya da yüklenirken uygulama kapanmaz.
    var isBackupBusy = false
    @ObservationIgnored private let file: JSONFile<Saved>
    @ObservationIgnored private var settingsWindow: NSWindow?
    @ObservationIgnored private var libraryWindow: NSWindow?
    @ObservationIgnored private var libraryID: Profile.ID?

    init(root: URL, vault: KeyVault? = nil, wiroVault: KeyVault? = nil, passwordKey: PasswordKey? = nil) {
        self.root = root
        settings = AppSettings(file: JSONFile(url: root.appending(path: "ayarlar.json")))
        blocker = ContentBlocker(settings: settings)
        updater = Updater(settings: settings)
        claude = ClaudeAccount(vault: vault ?? KeychainVault(root: root))
        wiro = WiroAccount(vault: wiroVault ?? KeychainVault(root: root, name: "Wiro API"))
        speed = SpeedTest(file: JSONFile(url: root.appending(path: "hiz-testi.json")))
        widgets = WidgetData(file: root.appending(path: "widgetlar.json"))
        appLinks = AppLinks(file: JSONFile(url: root.appending(path: "uygulama-izinleri.json")))
        webApps = WebAppStore(root: root)
        passwordLock = PasswordLock(key: passwordKey ?? ChipKey(file: root.appending(path: "sifre-anahtari")))
        file = JSONFile(url: root.appending(path: "profiller.json"))
        super.init()
        if let saved = file.load(), !saved.profiles.isEmpty {
            profiles = saved.profiles
            toRemove = saved.toRemove ?? []
            openIDs = saved.open.filter { id in saved.profiles.contains { $0.id == id } }
            extras = (saved.extras ?? []).filter { openIDs.contains($0.profile) }
        } else {
            profiles = recoverProfiles()
            save()
        }
    }

    /// Profil listesi yoksa: önceki sürümün dosyalarını ilk profile taşır, sahipsiz profil klasörlerini geri alır.
    private func recoverProfiles() -> [Profile] {
        let fm = FileManager.default
        let first = folder(Profile.firstID)
        for name in ["oturum.json", "yer-isaretleri.json"] {
            let old = root.appending(path: name), new = first.appending(path: name)
            guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { continue }
            try? fm.createDirectory(at: first, withIntermediateDirectories: true)
            try? fm.moveItem(at: old, to: new)
        }
        let names = (try? fm.contentsOfDirectory(atPath: root.appending(path: "profiller").path)) ?? []
        let others = names.compactMap(UUID.init(uuidString:)).filter { $0 != Profile.firstID }
        return [Profile(id: Profile.firstID, name: "Kişisel")]
            + others.enumerated().map { Profile(id: $1, name: "Kurtarılan \($0 + 1)") }
    }

    func folder(_ id: Profile.ID) -> URL { root.appending(path: "profiller/\(id.uuidString)") }

    private func save() {
        let kept = extras.filter { !isTemporary($0.profile) }
        do { try file.save(Saved(profiles: profiles, open: openIDs, toRemove: toRemove, extras: kept.isEmpty ? nil : kept)) } catch { NSLog("Profiller kaydedilemedi: \(error)") }
    }

    func profile(_ id: Profile.ID) -> Profile? { (profiles + temporary).first { $0.id == id } }

    // MARK: Tarayıcı durumu

    var current: Browser? { currentWindow.flatMap { browsers[$0] } }

    private static func dataStore(_ id: Profile.ID) -> WKWebsiteDataStore {
        id == Profile.firstID ? .default() : WKWebsiteDataStore(forIdentifier: id)
    }

    func siteStore(_ id: Profile.ID) -> WKWebsiteDataStore { browsers[id]?.configuration.websiteDataStore ?? Self.dataStore(id) }

    /// Çerez kopyalanabilecek öbür profiller; penceresi kapalı olanlar da dahil.
    func cookieTargets(excluding browser: Browser) -> [(profile: Profile, store: WKWebsiteDataStore)] {
        (profiles + temporary).compactMap { p in
            if let open = browsers[p.id] { return open.configuration === browser.configuration ? nil : (p, open.configuration.websiteDataStore) }
            return isTemporary(p.id) ? nil : (p, Self.dataStore(p.id))
        }
    }

    func browser(for id: Profile.ID) -> Browser {
        if let b = browsers[id] { return b }
        if temporary.contains(where: { $0.id == id }) {
            let b = Browser(settings: settings, isTemporary: true,     // depo yalnızca bellekte
                            chats: ChatStore(account: claude, settings: settings), images: ImageStore(account: wiro, settings: settings), ssh: SSHStore(lock: passwordLock), sql: SQLStore(lock: passwordLock))
            blocker.attach(b.configuration.userContentController)
            browsers[id] = b
            return b
        }
        let dir = folder(id)
        let configuration = WebEngine.makeConfiguration(store: Self.dataStore(id))
        blocker.attach(configuration.userContentController)
        let b = Browser(
            sessionFile: JSONFile(url: dir.appending(path: "oturum.json")),
            bookmarks: BookmarkStore(file: JSONFile(url: dir.appending(path: "yer-isaretleri.json"))),
            favicons: FaviconStore(folder: dir.appending(path: "ikonlar")),
            settings: settings,
            history: HistoryStore(file: dir.appending(path: "gecmis.sqlite")),
            downloads: DownloadStore(file: JSONFile(url: dir.appending(path: "indirmeler.json")), settings: settings),
            zooms: ZoomStore(file: JSONFile(url: dir.appending(path: "yakinlastirma.json"))),
            start: StartStore(file: JSONFile(url: dir.appending(path: "yeni-sekme.json")),
                              favorites: BookmarkStore(file: JSONFile(url: dir.appending(path: "favoriler.json")))),
            chats: ChatStore(folder: dir.appending(path: "sohbetler"), account: claude, profile: id, settings: settings),
            images: ImageStore(folder: dir.appending(path: "gorseller"), account: wiro, profile: id, settings: settings),
            passwords: PasswordStore(file: dir.appending(path: "sifreler.json"), lock: passwordLock),
            ssh: SSHStore(file: dir.appending(path: "ssh.json"), lock: passwordLock),
            sql: SQLStore(file: dir.appending(path: "sql.json"), lock: passwordLock),
            appLinks: appLinks,
            webApps: webApps,
            configuration: configuration
        )
        if settings.values.historyDays > 0 { b.history.removeOlder(than: .now - Double(settings.values.historyDays) * 86400) }
        browsers[id] = b
        return b
    }

    /// Açık pencereler ve profilleri.
    var openBrowsers: [(profile: Profile, browser: Browser)] {
        (profiles + temporary).flatMap { p in windowIDs(of: p.id).compactMap { browsers[$0] }.map { (p, $0) } }
    }

    private struct PageLook {
        let dark: Bool, darkExceptions: Set<String>, copyEverywhere: Bool, copySites: Set<String>
    }

    /// Engelleme, karartma ve kopyalama ayarlarını açık bütün pencerelere uygular; ayar değişince yeniden çalışır.
    func followPageSettings() {
        let now = withObservationTracking {
            let v = settings.values
            return PageLook(dark: v.darkPages, darkExceptions: v.darkExceptions, copyEverywhere: v.unlocksCopyEverywhere, copySites: v.copySites)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followPageSettings() }
        }
        if let last = lastLook {
            if last.dark != now.dark || last.darkExceptions != now.darkExceptions { browsers.values.forEach { $0.darkPagesChanged() } }
            if last.copyEverywhere != now.copyEverywhere || last.copySites != now.copySites { browsers.values.forEach { $0.copyUnlockChanged() } }
        }
        lastLook = now
        Task { await blocker.refresh() }
    }

    func saveSessions() {
        browsers.values.forEach {
            $0.saveSession()
            $0.chats.stopAll()
        }
    }

    // MARK: Düzenleme

    @discardableResult
    func add(name: String, colorHex: String? = nil) -> Profile {
        let unused = Profile.palette.first { hex in !profiles.contains { $0.colorHex == hex } }
        let p = Profile(name: name, colorHex: colorHex ?? unused ?? Profile.palette[0])
        profiles.append(p)
        save()
        return p
    }

    func update(_ profile: Profile) {
        guard let i = profiles.firstIndex(where: { $0.id == profile.id }), profiles[i] != profile else { return }
        profiles[i] = profile
        save()
    }

    func photo(of p: Profile) -> NSImage? {
        guard let name = p.photo else { return nil }
        if let old = photos[name] { return old }
        let image = NSImage(contentsOf: folder(p.id).appending(path: name))
        photos[name] = image
        return image
    }

    /// Fotoğrafı kare kırpıp profilin klasörüne koyar; `nil` baş harflere döner. Resim okunamazsa `false`.
    @discardableResult
    func setPhoto(_ data: Data?, for id: Profile.ID) -> Bool {
        guard var p = profiles.first(where: { $0.id == id }) else { return false }
        let old = p.photo
        p.photo = nil
        if let data {
            guard let png = ProfilePhoto.square(data) else { return false }
            let name = "foto-\(UUID().uuidString).png", dir = folder(id)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try png.write(to: dir.appending(path: name), options: .atomic)
            } catch { return false }
            p.photo = name
        }
        update(p)
        if let old {
            photos[old] = nil
            try? FileManager.default.removeItem(at: folder(id).appending(path: old))
        }
        return true
    }

    /// Profili bütün site verisiyle siler. Klasörü (yer işaretleri dahil) Çöp Sepeti'ne gider.
    func delete(_ id: Profile.ID) async {
        guard profiles.count > 1, profiles.contains(where: { $0.id == id }) else { return }
        profiles.removeAll { $0.id == id }
        openIDs.removeAll { $0 == id }
        if !windows.isEmpty, windows.keys.allSatisfy({ owner($0) == id }) { openWindow(profiles[0].id) }
        closeLibrary(of: id)
        for w in windowIDs(of: id) {
            browsers.removeValue(forKey: w)?.shutDown(saving: false)
            windows.removeValue(forKey: w)?.close()
            if currentWindow == w { currentWindow = windows.keys.first }
        }
        extras.removeAll { $0.profile == id }
        save()
        let dir = folder(id)
        if FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        }

        await claude.remove(for: id)
        await wiro.remove(for: id)

        // İçerik hemen silinir; bu, depo kullanımdayken de çalışır.
        let store = Self.dataStore(id)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        if id != Profile.firstID {
            toRemove.append(id)
            save()
        }
    }

    /// Silinmiş profillerin boş depolarını kaldırır. WebKit, depo kullanımdayken izin vermediği için
    /// açılışta, hiçbir sayfa yüklenmeden çağrılır.
    func removeLeftoverStores() async {
        for id in toRemove where (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil {
            toRemove.removeAll { $0 == id }
        }
        save()
    }

    // MARK: Yedekleme

    /// Açık pencerelerin son hâlini diske yazar.
    func flushSessions(of id: Profile.ID) { windowIDs(of: id).forEach { browsers[$0]?.saveSession() } }

    /// Profilin bütün pencerelerindeki sekmeler, tek pencerede toplanmış.
    func savedTabs(of id: Profile.ID) -> Session? {
        let files = [JSONFile<Session>(url: folder(id).appending(path: "oturum.json"))] + extras.filter { $0.profile == id }.compactMap(sessionFile)
        let all = files.compactMap { $0.load() }
        guard var first = all.first else { return nil }
        for s in all.dropFirst() {
            first.tabs += s.tabs
            if let more = s.groups { first.groups = (first.groups ?? []) + more }
        }
        return first
    }

    /// Yedekten gelen profile yer açar. Kimliği boştaysa korunur; silinmeyi bekleyen depoya denk gelirse yenisi verilir.
    func addRestored(_ p: Profile) -> Profile.ID {
        let isFree = !profiles.contains { $0.id == p.id } && !toRemove.contains(p.id)
        let new = Profile(id: isFree ? p.id : UUID(), name: p.name, colorHex: p.colorHex)
        profiles.append(new)
        save()
        return new.id
    }

    /// Dosyaları değişecek profilin pencerelerini kapatır. `true`: açıktı, sonra `reopen` ile açılmalı.
    func closeForRestore(_ id: Profile.ID, keepingWindows: Bool) -> Bool {
        let wasOpen = windows.keys.contains { owner($0) == id }
        flushSessions(of: id)
        closeLibrary(of: id)
        for w in windowIDs(of: id) {
            browsers.removeValue(forKey: w)?.shutDown(saving: false)
            windows.removeValue(forKey: w)?.close()
            if currentWindow == w { currentWindow = nil }
        }
        if !keepingWindows { extras.filter { $0.profile == id }.forEach(forget) }
        if currentWindow == nil { currentWindow = windows.keys.first }
        save()
        return wasOpen
    }

    func reopen(_ ids: [Profile.ID]) {
        ids.forEach(openWindow)
        openExtras(of: ids)
        save()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Pencereler

    /// Son kapanışta açık olan profilleri geri açar.
    func openInitialWindows() {
        let ids = openIDs.isEmpty ? [profiles[0].id] : openIDs
        ids.forEach(openWindow)
        openExtras(of: ids)
        save()
    }

    /// Profillerin kayıtlı ikinci, üçüncü… pencereleri.
    private func openExtras(of ids: [Profile.ID]) {
        for e in extras.filter({ ids.contains($0.profile) }) where windows[e.id] == nil {
            let file = sessionFile(e)
            if settings.values.launch == .restore, file?.load() != nil {
                let b = browser(for: e.profile).sibling(sessionFile: file)
                browsers[e.id] = b
                show(makeWindow(e.id, profile: e.profile, browser: b), as: e.id)
            } else { forget(e) }
        }
    }

    private func owner(_ window: UUID) -> Profile.ID { extras.first { $0.id == window }?.profile ?? window }

    /// Profilin pencereleri; ilki ana penceresi.
    private func windowIDs(of profile: Profile.ID) -> [UUID] {
        [profile] + extras.filter { $0.profile == profile }.map(\.id)
    }

    private func sessionFile(_ e: Extra) -> JSONFile<Session>? {
        isTemporary(e.profile) ? nil : JSONFile(url: folder(e.profile).appending(path: "pencereler/\(e.id.uuidString).json"))
    }

    private func forget(_ e: Extra) {
        if let file = sessionFile(e) { try? FileManager.default.removeItem(at: file.url) }
        extras.removeAll { $0.id == e.id }
    }

    func show(_ browser: Browser) {
        guard let id = browsers.first(where: { $0.value === browser })?.key, let w = windows[id] else { return }
        currentWindow = id
        w.makeKeyAndOrderFront(nil)
    }

    /// Dışarıdan gelen bağlantılar son kullanılan pencerede açılır; geçici pencereye karışmaz.
    func openFromOutside(_ urls: [URL]) {
        let urls = urls.filter { ["http", "https", "file"].contains($0.scheme?.lowercased()) }
        guard !urls.isEmpty else { return }
        if current?.isTemporary != false {
            if let open = windows.keys.first(where: { !isTemporary(owner($0)) }), let b = browsers[open] { show(b) } else { openWindow(profiles[0].id) }
        } else if let b = current { show(b) }
        guard let b = current else { return }
        urls.forEach(b.openFromOutside)
        NSApp.activate()
    }

    func openWindow(_ id: Profile.ID) {
        guard profile(id) != nil else { return }
        if let w = windows[id] { return w.makeKeyAndOrderFront(nil) }

        let w = makeWindow(id, profile: id, browser: browser(for: id))
        if !isTemporary(id) { w.setFrameAutosaveName("profil-\(id.uuidString)") }
        if !isTemporary(id), !openIDs.contains(id) { openIDs.append(id) }
        show(w, as: id)
        save()
    }

    private func show(_ w: NSWindow, as id: UUID) {
        windows[id] = w
        currentWindow = id
        w.makeKeyAndOrderFront(nil)
        browsers[id]?.startSleepTimer()
    }

    private func makeWindow(_ id: UUID, profile: Profile.ID, browser: Browser) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.tabbingMode = .disallowed
        w.isRestorable = false          // sekmeleri kendimiz geri getiriyoruz
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.contentMinSize = NSSize(width: 520, height: 360)
        w.delegate = self
        let host = NSHostingView(rootView: ContentView(profileID: profile, onTitle: { [weak w] in w?.title = $0 })
            .environment(browser).environment(self))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        if let other = windows.values.first { w.setFrameTopLeftPoint(NSPoint(x: other.frame.minX + 30, y: other.frame.maxY - 30)) }
        return w
    }

    /// ⇧⌘T: son kapanan sekmeyi öndeki pencerede, son kapanan pencereyi kendi penceresinde geri açar.
    func reopenClosed() {
        guard let browser = current, let id = currentWindow, let entry = browser.closed.takeLast() else { return }
        guard let frame = entry.window else { return browser.restore(entry) }
        let e = Extra(id: UUID(), profile: owner(id))
        extras.append(e)
        let b = browser.sibling(sessionFile: sessionFile(e), adopting: Tab())
        b.restore(entry)
        browsers[e.id] = b
        let w = makeWindow(e.id, profile: e.profile, browser: b)
        w.setFrame(frame, display: false)
        show(w, as: e.id)
        b.saveSession()
        save()
    }

    // MARK: Sekmeyi pencereler arasında taşıma

    /// Sekmeyi sayfasını yeniden yüklemeden kendi penceresine alır.
    @discardableResult
    func detach(_ tab: Tab, from browser: Browser) -> NSWindow? {
        guard browser.tabs.count > 1, let from = browsers.first(where: { $0.value === browser })?.key, let source = windows[from] else { return nil }
        let e = Extra(id: UUID(), profile: owner(from))
        extras.append(e)
        browser.release(tab)
        let b = browser.sibling(sessionFile: sessionFile(e), adopting: tab)
        browsers[e.id] = b
        let w = makeWindow(e.id, profile: e.profile, browser: b)
        if !source.styleMask.contains(.fullScreen) {
            w.setFrame(source.frame.offsetBy(dx: 30, dy: -30), display: false)
        }
        show(w, as: e.id)
        b.saveSession()
        save()
        return w
    }

    /// Şeritten dışarı çekilen sekme: penceresi fareyi izler, bırakılınca olduğu yerde kalır ya da
    /// üstüne bırakıldığı şeride katılır. `grab`: farenin sekmenin solundan uzaklığı.
    func tearOff(_ tab: Tab, from browser: Browser, grab: CGFloat) -> Bool {
        guard let from = browsers.first(where: { $0.value === browser })?.key, let source = windows[from] else { return false }
        let moving: NSWindow, offset: NSPoint
        if browser.tabs.count == 1 {
            guard !source.styleMask.contains(.fullScreen) else { return false }
            moving = source
            offset = NSPoint(x: TabStrip.trafficLights + grab, y: source.frame.height - TabStrip.height / 2)
        } else {
            guard let w = detach(tab, from: browser) else { return false }
            moving = w
            offset = NSPoint(x: TabStrip.trafficLights + grab, y: w.frame.height - TabStrip.height / 2)
        }
        func follow() {
            let p = NSEvent.mouseLocation
            moving.setFrameOrigin(NSPoint(x: p.x - offset.x, y: p.y - offset.y))
        }
        follow()
        while let e = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            follow()
            if e.type == .leftMouseUp { break }
        }
        moving.makeKeyAndOrderFront(nil)
        dropped(moving, at: NSEvent.mouseLocation)
        return true
    }

    /// Tek sekmeli pencere, aynı profilin başka bir penceresinin sekme şeridine bırakıldıysa ona katılır.
    func dropped(_ window: NSWindow, at p: NSPoint, onto number: Int? = nil) {
        guard let from = id(of: window), let source = browsers[from], source.tabs.count == 1, let tab = source.tabs.first else { return }
        let below = number ?? NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: window.windowNumber)
        guard let (to, target) = windows.first(where: { $0.value.windowNumber == below }), owner(to) == owner(from), let b = browsers[to],
              p.y > target.frame.maxY - TabStrip.height else { return }
        let width = min(220, (target.frame.width - TabStrip.trafficLights - 68) / CGFloat(b.tabs.count))
        source.release(tab)
        // Penceresi kapanacak; yandaki SSH bağlantısı da taşınır.
        if let side = source.takeSideTerminal(), side.terminal?.isLive == true { b.take(side, at: b.tabs.count) }
        b.take(tab, at: Int(((p.x - target.frame.minX - TabStrip.trafficLights) / width).rounded()))
        target.makeKeyAndOrderFront(nil)
        // Fare olayı hâlâ bu pencerede işleniyor olabilir.
        DispatchQueue.main.async { window.close() }
    }

    /// Yeni bir kullanıcı gibi başlayan pencere; her biri diğerlerinden de ayrıdır.
    func openTemporaryWindow() { openWindow(addTemporary().id) }

    func addTemporary() -> Profile {
        let p = Profile(name: "Geçici", colorHex: "#2E2E38")
        temporary.append(p)
        return p
    }

    private func isTemporary(_ id: Profile.ID) -> Bool { temporary.contains { $0.id == id } }

    private func id(of window: Any?) -> UUID? {
        windows.first { $0.value === window as? NSWindow }?.key
    }

    /// Klavyenin o an yazdığı pencere. Menü çubuğu bunu tuşa basılınca sorar: SwiftUI menüyü geç yenilediği için
    /// menünün kurulduğu andaki pencere artık öndeki olmayabilir.
    var front: Browser? { id(of: NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow).flatMap { browsers[$0] } ?? current }

    func isBrowserWindow(_ window: NSWindow) -> Bool { id(of: window) != nil }

    func closeCurrentWindow() { currentWindow.flatMap { windows[$0] }?.performClose(nil) }

    func windowDidBecomeKey(_ n: Notification) {
        guard let id = id(of: n.object) else { return }
        currentWindow = id
        browsers[id]?.showErrorsHere()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let id = id(of: sender), let browser = browsers[id] else { return true }
        guard Self.confirmDisconnecting(browser.liveTerminals), Self.confirmDiscarding(browser.unsavedDatabases) else { return false }
        guard windowIDs(of: owner(id)).count == 1 else { return true }
        return Self.confirmStopping(browser.downloads.running.count)
    }

    /// Süren indirme varsa sorar. `true`: kapatılabilir.
    static func confirmStopping(_ count: Int) -> Bool {
        guard count > 0 else { return true }
        let a = NSAlert()
        a.messageText = count == 1 ? "Bir indirme sürüyor" : "\(count) indirme sürüyor"
        a.informativeText = "Kapatırsan yarıda kalır."
        a.addButton(withTitle: "Beklemeye Devam Et")
        a.addButton(withTitle: "Kapat").hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    /// Açık SSH bağlantısı varsa sorar; kapanınca sunucuda süren komutlar yarıda kalabilir.
    static func confirmDisconnecting(_ count: Int) -> Bool {
        guard count > 0 else { return true }
        let a = NSAlert()
        a.messageText = count == 1 ? "SSH bağlantısı açık" : "\(count) SSH bağlantısı açık"
        a.informativeText = "Kapatırsan bağlantı kesilir, sunucuda çalışan komut yarıda kalabilir."
        a.addButton(withTitle: "Açık Kalsın")
        a.addButton(withTitle: "Kapat").hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    var liveTerminals: Int { browsers.values.reduce(0) { $0 + $1.liveTerminals } }

    /// Veritabanı sekmesinde uygulanmamış değişiklik ya da kaydedilmemiş sorgu varsa sorar.
    static func confirmDiscarding(_ count: Int) -> Bool {
        guard count > 0 else { return true }
        let a = NSAlert()
        a.messageText = count == 1 ? "Veritabanı sekmesinde kaydedilmemiş iş var" : "\(count) veritabanı sekmesinde kaydedilmemiş iş var"
        a.informativeText = "Kapatırsan uygulanmamış tablo değişiklikleri ve kaydedilmemiş sorgular kaybolur."
        a.addButton(withTitle: "Açık Kalsın")
        a.addButton(withTitle: "Kapat").hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    var unsavedDatabases: Int { browsers.values.reduce(0) { $0 + $1.unsavedDatabases } }

    var runningDownloads: Int { browsers.reduce(0) { sum, b in sum + (owner(b.key) == b.key ? b.value.downloads.running.count : 0) } }

    func windowWillClose(_ n: Notification) {
        guard let id = id(of: n.object) else { return }
        let profile = owner(id), others = extras.filter { $0.profile == profile && $0.id != id }
        if id != profile || !others.isEmpty { return closed(id, of: profile, others: others) }
        windows[id] = nil
        // Son pencere kapanınca uygulama da kapanır; o profil açılışta geri gelsin.
        if windows.keys.contains(where: { !isTemporary($0) }) { openIDs.removeAll { $0 == id } }
        save()
        closeLibrary(of: id)
        browsers[id]?.shutDown(saving: true)
        browsers[id] = nil
        temporary.removeAll { $0.id == id }
        if currentWindow == id { currentWindow = windows.keys.first }
    }

    private func closeLibrary(of profile: Profile.ID) {
        if let library = libraryWindow, libraryID == profile { library.contentView = nil; library.close() }
    }

    /// Profilin başka penceresi varken biri kapandı: sekmeleri gider, öbürleri kalır.
    private func closed(_ id: UUID, of profile: Profile.ID, others: [Extra]) {
        let old = windows.removeValue(forKey: id)
        if let b = browsers[id] { b.remember(b.tabs, window: old?.frame ?? .zero) }
        browsers.removeValue(forKey: id)?.shutDown(saving: false, isLast: false)
        if let e = extras.first(where: { $0.id == id }) {
            forget(e)
        } else if let e = others.first(where: { $0.id == currentWindow }) ?? others.first {
            // Ana pencere kapandı: kalanlardan biri onun yerine geçer.
            let w = windows.removeValue(forKey: e.id), b = browsers.removeValue(forKey: e.id)
            forget(e)
            windows[id] = w
            browsers[id] = b
            if !isTemporary(profile) {
                b?.moveSession(to: JSONFile(url: folder(profile).appending(path: "oturum.json")))
                old?.setFrameAutosaveName("")
                if let w {
                    let frame = w.frame
                    w.setFrameAutosaveName("profil-\(profile.uuidString)")
                    w.setFrame(frame, display: true)
                }
            }
            if currentWindow == e.id { currentWindow = id }
        }
        if currentWindow.map({ windows[$0] == nil }) ?? true { currentWindow = profile }
        save()
    }

    // MARK: Ayarlar penceresi

    func showSettings(_ page: SettingsPage? = nil) {
        if settingsWindow == nil {
            settingsWindow = Self.panelWindow("Ayarlar", width: 720, height: 520)
        }
        if page != nil || settingsWindow?.isVisible != true {
            settingsWindow?.contentView = NSHostingView(rootView: SettingsView(page: page ?? .general).environment(self))
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Öndeki profilin çerezleri ve site verileri.
    func showLibrary(_ page: LibraryPage) {
        guard let id = currentID, let browser = current else { return }
        let w = libraryWindow ?? Self.panelWindow("Site Verisi", width: 900, height: 600)
        libraryWindow = w
        libraryID = id
        w.contentView = NSHostingView(rootView: LibraryView(page: page, profileName: profile(id)?.name ?? "")
            .environment(browser).environment(self))
        w.makeKeyAndOrderFront(nil)
    }

    /// Yeni sürüm varsa öndeki pencerede sorar.
    func askForUpdateAtLaunch() async {
        guard await updater.checkAtLaunch(), let window = currentWindow.flatMap({ windows[$0] }) ?? windows.values.first, window.attachedSheet == nil else { return }
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: UpdatePrompt(updater: updater) { [weak window, weak sheet] in
            if let sheet { window?.endSheet(sheet) }
        })
        // Yoksa macOS, soru açıkken uygulamanın kapanmasına (⌘Q ve güncelleme sonrası yeniden başlatma) izin vermez.
        sheet.preventsApplicationTerminationWhenModal = false
        window.beginSheet(sheet, completionHandler: nil)
    }

    func checkForUpdates() {
        showAbout()
        Task { await updater.check() }
    }

    func showAbout() {
        if aboutWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "WoxBrowser Hakkında"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.isRestorable = false
            let view = NSHostingView(rootView: AboutView(updater: updater).ignoresSafeArea())
            w.contentView = view
            w.setContentSize(view.fittingSize)
            w.center()
            aboutWindow = w
        }
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    private static func panelWindow(_ title: String, width: CGFloat, height: CGFloat) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.contentMinSize = NSSize(width: 640, height: 420)
        w.center()
        return w
    }

    func askForNewProfile() {
        let a = NSAlert()
        a.messageText = "Yeni Profil"
        a.informativeText = "Kendi oturumları, sekmeleri ve yer işaretleri olur. Rengini Ayarlar'dan değiştirebilirsin."
        a.addButton(withTitle: "Oluştur")
        a.addButton(withTitle: "Vazgeç")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Örn. İş"
        a.accessoryView = field
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        openWindow(add(name: name.isEmpty ? "Profil \(profiles.count + 1)" : name).id)
    }
}
