import AppKit
import Observation
import WebKit

/// Bir profilin penceresinin durumu: sekmeler ve hangisinin seçili olduğu.
@Observable
final class Browser {
    var tabs: [Tab] = []
    var groups: [TabGroup] = []
    /// Adı ve rengi düzenlenen grup.
    var editingGroup: TabGroup.ID?
    private(set) var activeID: Tab.ID
    /// Kullanıcıya gösterilecek kısa bilgi.
    var message: String?
    /// Her artışta adres çubuğu odaklanır.
    private(set) var addressFocusRequest = 0

    let bookmarks: BookmarkStore
    let favicons: FaviconStore
    let settings: AppSettings
    let history: HistoryStore
    let downloads: DownloadStore
    /// Geçici pencerede yok; orada şifre ne sorulur ne önerilir.
    let passwords: PasswordStore?
    /// Profilin SSH sunucuları.
    let ssh: SSHStore
    /// Profilin veritabanı sunucuları ve kayıtlı sorguları.
    let sql: SQLStore
    let appLinks: AppLinks
    /// Yüklü siteler; yüklenmiş bir sitenin kendi penceresinde yok.
    let webApps: WebAppStore?
    /// Bu pencere yüklenmiş bir siteye aitse o site.
    let webApp: WebAppInfo?
    /// Sunucular sayfasında düzenlenen kayıt.
    var editingServer: SSHServer?
    /// Veritabanları sayfasında düzenlenen kayıt.
    var editingDatabase: SQLServer?
    /// Kapanınca hiçbir şey saklamayan pencere.
    let isTemporary: Bool
    /// Yeni sekme sayfasının görünümü ve favori kartları.
    let start: StartStore
    @ObservationIgnored let configuration: WKWebViewConfiguration
    var showsPalette = false
    /// Sayfanın sağında açılan panel; aynı anda yalnızca biri görünür.
    enum SidePanel { case chat, images, speed, terminal, pageSpeed }
    var panel: SidePanel?
    var showsChat: Bool { get { panel == .chat } set { show(.chat, newValue) } }
    var showsImages: Bool { get { panel == .images } set { show(.images, newValue) } }
    var showsSpeed: Bool { get { panel == .speed } set { show(.speed, newValue) } }
    private func show(_ p: SidePanel, _ on: Bool) {
        guard on else { return panel == p ? panel = nil : () }
        guard panel != p else { return }
        // Yeniden açılan panel temiz başlar; öncekiler geçmiş listesindedir.
        if p == .chat { chats.startFresh() } else if p == .images { images.startFresh() }
        panel = p
    }
    /// Yan paneldeki SSH bağlantısı; sekmelerde görünmez, panel kapalıyken de sürer.
    private(set) var sideTerminal: Tab?
    @ObservationIgnored let pageSpeed = PageSpeed()

    /// Lighthouse panelini bulunulan sayfanın adresiyle açar; ölçüm düğmeye basınca başlar.
    func measurePage() {
        pageSpeed.reset(active.internalPage == nil ? active.url : nil)
        panel = .pageSpeed
    }
    let chats: ChatStore
    let images: ImageStore
    /// Profilin son kapanan sekmeleri.
    let closed: ClosedTabs
    /// Kilide tıklayınca açılan bağlantı ve sertifika penceresi.
    var showsSiteInfo = false
    @ObservationIgnored private var lookups: [String: DomainLookup] = [:]
    /// Sayfa araçlarının (ekran görüntüsü, renk…) gösterilen sonucu.
    var toolResult: ToolResult?

    // Sayfada bul
    private(set) var isFinding = false
    private(set) var findFailed = false
    private(set) var findFocusRequest = 0
    var findText = ""

    /// Profilin bütün pencerelerinde ortak.
    let zooms: ZoomStore

    @ObservationIgnored private var sessionFile: JSONFile<Session>?
    @ObservationIgnored private var isShutDown = false
    @ObservationIgnored private var sleepTimer: Task<Void, Never>?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    /// `sessionFile` verilmezse hiçbir şey diske yazılmaz (testler için).
    init(sessionFile: JSONFile<Session>? = nil, bookmarks: BookmarkStore = BookmarkStore(),
         favicons: FaviconStore = FaviconStore(), settings: AppSettings = AppSettings(), isTemporary: Bool = false,
         history: HistoryStore = HistoryStore(), downloads: DownloadStore? = nil,
         zooms: ZoomStore = ZoomStore(), start: StartStore = StartStore(), chats: ChatStore? = nil, images: ImageStore? = nil, closed: ClosedTabs = ClosedTabs(), passwords: PasswordStore? = nil, ssh: SSHStore = SSHStore(), sql: SQLStore = SQLStore(), appLinks: AppLinks = AppLinks(), webApps: WebAppStore? = nil, webApp: WebAppInfo? = nil,
         configuration: WKWebViewConfiguration = WebEngine.makeConfiguration(store: .nonPersistent()), adopting tab: Tab? = nil) {
        self.bookmarks = bookmarks
        self.favicons = favicons
        self.settings = settings
        self.isTemporary = isTemporary
        self.history = history
        self.downloads = downloads ?? DownloadStore(settings: settings)
        self.ssh = ssh
        self.sql = sql
        self.appLinks = appLinks
        self.webApps = webApps
        self.webApp = webApp
        self.passwords = isTemporary ? nil : passwords
        self.configuration = configuration
        self.zooms = zooms
        self.start = start
        self.chats = chats ?? ChatStore(settings: settings)
        self.closed = closed
        self.images = images ?? ImageStore(settings: settings)
        self.sessionFile = sessionFile
        let saved = tab == nil && settings.values.launch == .restore ? sessionFile?.load() : nil
        var restored = saved?.tabs.map { Tab(url: $0.url, title: $0.title) } ?? [tab].compactMap(\.self)
        if restored.isEmpty { restored = [Tab(url: settings.values.newTabURL)] }
        let index = min(max(saved?.activeIndex ?? 0, 0), restored.count - 1)
        activeID = restored[index].id
        tabs = restored
        for tab in tabs { tab.browser = self }
        if let saved, let old = saved.groups {
            groups = old
            for (tab, s) in zip(tabs, saved.tabs) { tab.groupID = s.group }
            tidyGroups()
        }
        installPageScripts()
        showErrorsHere()
        // Yalnızca seçili sekme yüklenir; diğerleri tıklanana kadar uykuda kalır.
        active.wake()
        if active.url == nil { addressFocusRequest = 1 }
    }

    /// Aynı profilin yeni penceresi; `tab` verilirse onu alır, yoksa `sessionFile`'daki sekmeleri açar.
    func sibling(sessionFile: JSONFile<Session>?, adopting tab: Tab? = nil) -> Browser {
        Browser(sessionFile: sessionFile, bookmarks: bookmarks, favicons: favicons, settings: settings, isTemporary: isTemporary,
                history: history, downloads: downloads, zooms: zooms, start: start, chats: chats, images: images, closed: closed,
                passwords: passwords, ssh: ssh, sql: sql, appLinks: appLinks, webApps: webApps, configuration: configuration, adopting: tab)
    }

    /// Ortak yer işaretlerinin hataları öndeki pencerede görünür.
    func showErrorsHere() {
        bookmarks.onError = { [weak self] in self?.message = $0 }
        start.favorites.onError = bookmarks.onError
    }

    // MARK: Oturum

    /// Bundan sonra oturumu başka dosyaya yazar.
    func moveSession(to file: JSONFile<Session>?) {
        sessionFile = file
        saveSession()
    }

    var session: Session {
        Session(tabs: tabs.map { .init(url: $0.url, title: $0.title, group: $0.groupID) },
                activeIndex: tabs.firstIndex { $0.id == activeID } ?? 0,
                groups: groups.isEmpty ? nil : groups)
    }

    /// Art arda gelen değişiklikleri birleştirip bir saniye sonra yazar.
    func sessionChanged() {
        guard sessionFile != nil, !isShutDown, pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.saveSession()
        }
    }

    func saveSession() {
        pendingSave?.cancel()
        pendingSave = nil
        do { try sessionFile?.save(session) } catch { NSLog("Oturum kaydedilemedi: \(error)") }
    }

    var active: Tab { tabs.first { $0.id == activeID } ?? tabs[0] }

    // MARK: Sekmeler

    @discardableResult
    func newTab(url: URL? = nil, select selected: Bool = true) -> Tab {
        let tab = Tab()
        // Sayfadan açılan bağlantı aynı grupta kalır, boş yeni sekme grubun dışında açılır.
        insert(tab, select: selected, inGroup: url != nil)
        if let url {
            tab.load(url)
        } else {
            if let home = settings.values.newTabURL { tab.load(home) }
            if selected { focusAddress() }
        }
        return tab
    }

    /// Boş yeni sekmedeyse orada, değilse grupların dışında yeni sekmede açar.
    func openFromOutside(_ url: URL) {
        if active.url != nil || active.webView != nil { insert(Tab(), select: true, inGroup: false) }
        active.load(url)
        DispatchQueue.main.async { self.focusPage() }
    }

    /// Geçmiş, indirilenler gibi sayfalar: açıksa o sekmeye geçer, boş sekmedeyse onu kullanır.
    func show(_ page: InternalPage) {
        if let open = tabs.first(where: { $0.internalPage == page && InternalPage.sshID($0.url) == nil && InternalPage.sqlID($0.url) == nil }) { return select(open) }
        if active.url == nil, active.webView == nil { return active.load(page.url) }
        let tab = Tab()
        insert(tab, select: false, inGroup: false)
        tab.load(page.url)
        select(tab)
    }

    /// Sunucuya bağlanır. Açık bir bağlantısı varsa o sekmeye geçer; `another` her zaman yeni oturum açar.
    /// `place` verilmezse ayardaki yerde açılır.
    func connect(to server: SSHServer, another: Bool = false, in place: Preferences.SSHPlace? = nil) {
        func isOpen(_ t: Tab) -> Bool { t.terminal?.server.id == server.id && t.terminal?.isLive == true }
        if !another {
            if let side = sideTerminal, isOpen(side) { return place == .tab ? moveSideTerminalToTab() : (panel = .terminal) }
            if let open = tabs.first(where: isOpen) {
                guard place == .panel else { return select(open) }
                parkSideTerminal()
                release(open)
                return showBeside(open)
            }
        }
        if place ?? settings.values.sshPlace == .panel {
            parkSideTerminal()
            let tab = Tab()
            tab.browser = self
            tab.load(InternalPage.sshURL(server.id))
            tab.openTerminal()?.start()
            return showBeside(tab)
        }
        let url = InternalPage.sshURL(server.id)
        let tab: Tab
        if (active.url == nil && active.webView == nil) || (active.internalPage == .ssh && active.terminal == nil) { tab = active } else {
            tab = Tab()
            insert(tab, select: false, inGroup: false)
        }
        tab.load(url)
        tab.openTerminal()?.start()
        if tab.id != activeID { select(tab) }
    }

    /// Veritabanı sunucusunun çalışma alanını açar ve bağlanır. Açığı varsa o sekmeye geçer; `another` yeni sekme açar.
    func connect(to server: SQLServer, another: Bool = false) {
        if !another, let open = tabs.first(where: { $0.database?.server.id == server.id }) {
            select(open)
            if open.database?.isLive == false { open.database?.start() }
            return
        }
        let tab: Tab
        if (active.url == nil && active.webView == nil) || (active.internalPage == .sql && active.database == nil) { tab = active } else {
            tab = Tab()
            insert(tab, select: false, inGroup: false)
        }
        tab.load(InternalPage.sqlURL(server.id))
        tab.openDatabase()?.start()
        if tab.id != activeID { select(tab) }
    }

    private func showBeside(_ tab: Tab) {
        tab.browser = self
        sideTerminal = tab
        panel = .terminal
    }

    /// Panele başka bağlantı gelirken açık olan kesilmez, sekmeye geçer.
    private func parkSideTerminal() {
        guard let old = sideTerminal else { return }
        sideTerminal = nil
        if old.terminal?.isLive == true { insert(old, select: false, inGroup: false) } else { old.terminal?.end() }
    }

    func moveSideTerminalToTab() {
        guard let tab = takeSideTerminal() else { return }
        insert(tab, select: true, inGroup: false)
    }

    /// Paneldeki bağlantıyı kesmeden bırakır; başka pencere alabilir.
    func takeSideTerminal() -> Tab? {
        defer { sideTerminal = nil; if panel == .terminal { panel = nil } }
        return sideTerminal
    }

    func closeSideTerminal() {
        guard ProfileManager.confirmDisconnecting(sideTerminal?.terminal?.state == .connected ? 1 : 0) else { return }
        takeSideTerminal()?.terminal?.end()
    }

    /// Kullanıcı sekmeyi kapatmak istedi; açık SSH bağlantısı varsa önce sorar.
    func closeAsking(_ tab: Tab) {
        if ProfileManager.confirmDisconnecting(tab.terminal?.state == .connected ? 1 : 0), ProfileManager.confirmDiscarding(tab.database?.hasUnsaved == true ? 1 : 0) { close(tab) }
    }

    var liveTerminals: Int { (tabs + [sideTerminal].compactMap(\.self)).count { $0.terminal?.state == .connected } }
    /// Uygulanmamış tablo değişikliği ya da kaydedilmemiş sorgusu olan veritabanı sekmeleri.
    var unsavedDatabases: Int { tabs.count { $0.database?.hasUnsaved == true } }

    /// Sohbeti sekmede açar; zaten açıksa o sekmeye geçer.
    func showChat(_ id: Conversation.ID) {
        let url = InternalPage.chatURL(id)
        if let open = tabs.first(where: { $0.url == url }) { return select(open) }
        if active.url == nil, active.webView == nil { return active.load(url) }
        let tab = Tab()
        insert(tab, select: false, inGroup: false)
        tab.load(url)
        select(tab)
    }

    /// Alan adı sorgusunu açar; açık bir sorgu sekmesi varsa onu kullanır.
    func lookUp(_ host: String, _ section: DomainLookup.Section) {
        guard let domain = DomainLookup.domain(from: host) else { return show(.lookup) }
        lookup(for: domain).section = section
        show(.lookup)
        active.load(InternalPage.lookupURL(domain))
    }

    func lookUpActiveSite() {
        if let host = active.url?.host(), active.internalPage == nil, !SiteSecurity.isLocal(host) { lookUp(host, .subdomains) } else { show(.lookup) }
    }

    /// Boş alan adı araması; sonuçlar sekme değişince kaybolmaz.
    @ObservationIgnored let domains = DomainSearch()

    func lookup(for domain: String) -> DomainLookup {
        if let old = lookups[domain] { return old }
        let new = DomainLookup(domain: domain)
        lookups[domain] = new
        return new
    }

    /// Bir sayfanın açtığı yeni pencereyi sekme olarak alır.
    func adopt(_ webView: WKWebView, url: URL?) {
        let tab = Tab(url: url)
        tab.openedByPage = true
        tab.attach(webView)
        insert(tab, select: true, inGroup: true)
    }

    private func insert(_ tab: Tab, select selected: Bool, inGroup: Bool) {
        tab.browser = self
        let group = active.groupID
        if inGroup { tab.groupID = group }
        let index = (inGroup || group == nil ? nil : tabs.lastIndex { $0.groupID == group })
            ?? tabs.firstIndex { $0.id == activeID } ?? tabs.count - 1
        tabs.insert(tab, at: index + 1)
        if selected { select(tab) }
        sessionChanged()
    }

    func select(_ tab: Tab) {
        active.lastUsed = .now
        active.assist.closeMenu()
        if activeID != tab.id { isFinding = false; findFailed = false; showsSiteInfo = false }
        activeID = tab.id
        if let g = group(tab.groupID), g.isCollapsed { edit(g.id) { $0.isCollapsed = false } }
        tab.lastUsed = .now
        tab.wake()
        sessionChanged()
    }

    /// Kapanan sekmeleri verilen sıralara yerleştirir; kalkmış gruplar geri gelir.
    func put(_ list: [(tab: Tab, index: Int, group: TabGroup?)]) {
        for (tab, index, group) in list {
            if let group {
                if !groups.contains(where: { $0.id == group.id }) { groups.append(group) }
                tab.groupID = group.id
            }
            tabs.insert(tab, at: min(index, tabs.count))
        }
        tidyGroups()
    }

    /// `remembers`: ⇧⌘T ile geri açılabilsin.
    func close(_ tab: Tab, remembers: Bool = true) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if remembers { remember([tab]) }
        if tabs.count == 1 { newTab() }
        remove(tab, at: index)
        tab.endSessions()
        tab.discardWebView()
    }

    /// Sekmeyi sayfasını kapatmadan bırakır; başka pencere alabilir.
    func release(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if tabs.count == 1 {
            let blank = Tab()
            blank.browser = self
            tabs.append(blank)
        }
        remove(tab, at: index)
        tab.groupID = nil
        tab.browser = nil
    }

    /// Başka pencerenin bıraktığı sekmeyi alır.
    func take(_ tab: Tab, at index: Int) {
        tab.browser = self
        tabs.insert(tab, at: groups.isEmpty ? min(max(index, 0), tabs.count) : tabs.count)
        select(tab)
    }

    private func remove(_ tab: Tab, at index: Int) {
        tabs.remove(at: index)
        if activeID == tab.id {
            // Daraltılmış grupları açmadan en yakın sekmeye geç.
            let visible = Set(visibleTabs.map(\.id))
            select(tabs[index...].first { visible.contains($0.id) } ?? tabs[..<index].last { visible.contains($0.id) }
                ?? tabs[min(index, tabs.count - 1)])
        }
        tidyGroups()
        sessionChanged()
    }

    /// Sonraki (+1) veya önceki (-1) görünür sekme; uçlarda başa döner.
    /// ⌘1–⌘8 şeritte görünen o sıradaki sekme, ⌘9 her zaman sonuncusu.
    func selectTab(number n: Int) {
        let list = visibleTabs
        if let tab = n == 9 ? list.last : list[safe: n - 1] { select(tab) }
    }

    func selectNeighbor(_ step: Int) {
        let tabs = visibleTabs
        guard let i = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        select(tabs[(i + step + tabs.count) % tabs.count])
    }

    // MARK: Sekme uyutma

    func startSleepTimer() {
        sleepTimer?.cancel()
        sleepTimer = Task { [weak self] in
            while !Task.isCancelled {
                // Ayar her turda yeniden okunur; değişiklik hemen geçerli olur.
                guard let limit = self.map({ $0.settings.values.sleepMinutes * 60 }) else { return }
                try? await Task.sleep(for: .seconds(min(15, limit / 2)))
                guard let self, !Task.isCancelled else { return }
                if self.settings.values.sleepEnabled { self.sleepIdleTabs(after: self.settings.values.sleepMinutes * 60) }
            }
        }
    }

    func sleepIdleTabs(after limit: TimeInterval) {
        for tab in tabs where tab.id != activeID && tab.webView != nil
            && Date.now.timeIntervalSince(tab.lastUsed) >= limit {
            // Her sekme ayrı kontrol edilir; takılan bir sayfa ötekileri bekletmez.
            Task { await tab.sleepIfIdle() }
        }
    }

    /// Pencere kapanırken sayfaları ve zamanlayıcıları bırakır. Profilin başka penceresi açıksa indirmeler ve sohbet sürer.
    func shutDown(saving: Bool, isLast: Bool = true) {
        sleepTimer?.cancel()
        if saving { saveSession() } else { pendingSave?.cancel() }
        isShutDown = true
        if isLast {
            downloads.cancelAll()
            chats.stopAll()
            if isTemporary || !saving { images.close() }
        }
        sideTerminal?.terminal?.end()
        for tab in tabs { tab.endSessions(); tab.discardWebView() }
    }

    /// Kapatılacak bir şey kalmadı mı? (Tek ve boş/başlangıç sekmesi.)
    var isOnlyFreshTab: Bool {
        tabs.count == 1 && (active.url == nil || active.url == settings.values.newTabURL)
    }

    // MARK: Yer işaretleri

    /// Normal tıklama aynı sekmede, ⌘ ile tıklama arka planda yeni sekmede açar.
    func open(bookmark url: URL) {
        if NSEvent.modifierFlags.contains(.command) {
            newTab(url: url, select: false)
        } else {
            active.load(url)
            DispatchQueue.main.async { self.focusPage() }
        }
    }

    /// Bulunulan yerde çubuk görünüyor mu?
    var showsBookmarkBar: Bool { !isTemporary && settings.values.barPlaces.contains(settings.values.barPlace(of: active.url)) }

    func toggleBookmarkBar() {
        let place = settings.values.barPlace(of: active.url)
        if settings.values.barPlaces.remove(place) == nil { settings.values.barPlaces.insert(place) }
    }

    // MARK: İndirmeler

    /// Sağ üstte kısa süre görünen indirme bildirimleri, en yenisi önde.
    private(set) var notices: [DownloadItem] = []

    func startDownload(_ download: WKDownload) { watch(downloads.start(download)) }

    func save(_ data: Data, as name: String) {
        Task { if let item = await downloads.save(data, as: name) { showNotice(item) } }
    }

    func retry(_ item: DownloadItem) {
        Task { if let new = await downloads.retry(item, using: active.webView ?? helperWebView) { watch(new) } }
    }

    /// Bildirim başlayınca görünür; uzun indirmede kaybolsa da bitince geri gelir.
    private func watch(_ item: DownloadItem) {
        item.onEnd = { [weak self, weak item] in
            guard let self, let item else { return }
            if item.record.state == .cancelled { hideNotice(item) } else { showNotice(item) }
        }
        showNotice(item)
    }

    private func showNotice(_ item: DownloadItem) {
        if !notices.contains(where: { $0 === item }) { notices = Array(([item] + notices).prefix(3)) }
    }

    func hideNotice(_ item: DownloadItem) { notices.removeAll { $0 === item } }

    /// Gösterebildiğimiz dosyalar sekmede, arşiv ve kurulum dosyaları kendi uygulamasında açılır.
    func open(download item: DownloadItem) {
        guard item.record.state == .finished, item.fileExists, let file = item.record.file else { return }
        guard LocalFile.opensInTab(file) else { NSWorkspace.shared.open(file); return }
        if let open = tabs.first(where: { $0.url == file }) { select(open) } else { newTab(url: file) }
    }

    /// Açık sayfa yokken indirme başlatmak için.
    @ObservationIgnored private(set) lazy var helperWebView = WebEngine.makeWebView(configuration: configuration)

    // MARK: Geçmiş

    func recordVisit(_ url: URL, title: String) {
        if settings.values.savesHistory, !isTemporary { history.add(url, title: title) }
    }

    var environment: SiteEnvironment {
        settings.values.showsEnvironment ? .of(active.url, marked: settings.values.environments) : .hidden
    }

    /// Karanlık mod ayarı değişti: yeni sayfalar ve açık olanlar güncellenir.
    func darkPagesChanged() {
        installPageScripts()
        for tab in tabs { tab.applyDarkPages(live: true) }
    }

    /// Kopyalama izni değişti.
    func copyUnlockChanged() {
        installPageScripts()
        for tab in tabs { tab.applyCopyUnlock() }
    }

    private func installPageScripts() {
        PageWatch.setScripts(on: configuration.userContentController,
                             extra: [DarkPages.userScript(settings.values), CopyUnlock.userScript(settings.values), Passkeys.userScript, StyleIf.userScript,
                                     passwords == nil ? nil : PasswordForms.userScript, webApp == nil ? nil : WebAppInfo.standaloneScript].compactMap(\.self)
                                 + (webApps == nil ? [] : InstallPrompt.scripts))
    }

    // MARK: Sayfada bul

    func startFind() {
        guard active.webView != nil else { return }
        isFinding = true
        findFocusRequest += 1
    }

    func endFind() {
        isFinding = false
        findFailed = false
        focusPage()
    }

    /// `restart`: yazı değişti; bulunan yerden ileri atlamadan yeniden ara.
    func find(forward: Bool, restart: Bool = false) {
        guard let webView = active.webView, !findText.isEmpty else { return findFailed = false }
        let text = findText
        let c = WKFindConfiguration()
        c.backwards = !forward
        c.wraps = true
        Task {
            if restart { _ = try? await webView.callAsyncJavaScript("getSelection().collapseToStart()", contentWorld: PageWatch.world) }
            let result = try? await webView.find(text, configuration: c)
            if text == findText { findFailed = result?.matchFound == false }
        }
    }

    // MARK: Yakınlaştırma

    static let zoomSteps = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    func zoom(for url: URL?) -> Double { url?.host().flatMap { zooms.values[$0] } ?? 1 }

    /// +1 büyütür, -1 küçültür, 0 gerçek boyuta döndürür. Aynı sitenin bütün sekmelerine uygulanır.
    func zoom(_ direction: Int) {
        guard let host = active.url?.host() else { return }
        let now = zoom(for: active.url)
        let new: Double = switch direction {
        case 1...: Self.zoomSteps.first { $0 > now + 0.001 } ?? now
        case ..<0: Self.zoomSteps.last { $0 < now - 0.001 } ?? now
        default: 1
        }
        zooms.set(new, for: host)
        for tab in tabs where tab.url?.host() == host { tab.applyZoom() }
    }

    // MARK: Adres çubuğu

    func focusAddress() { addressFocusRequest += 1 }

    /// Adres çubuğunun altındaki öneriler.
    @ObservationIgnored let suggester = AddressSuggester()

    func open(address text: String) {
        if let link = appLinks.typed(text), let app = appLinks.find(link) {
            let window = active.webView?.window ?? NSApp?.keyWindow
            Task {
                if await appLinks.ask(.init(url: link, site: nil, app: app), window) != .cancel { try? await appLinks.launch(link, app) }
            }
            return
        }
        guard let url = AddressParser.url(for: text, engine: settings.values.searchEngine) else { return }
        active.load(url)
    }

    func focusPage() {
        if let view = active.terminal?.view { view.window?.makeFirstResponder(view); return }
        guard let webView = active.webView else { return }
        webView.window?.makeFirstResponder(webView)
    }
}

/// Site başına yakınlaştırma; %100 olanlar tutulmaz.
@Observable
final class ZoomStore {
    private(set) var values: [String: Double]
    @ObservationIgnored private let file: JSONFile<[String: Double]>?

    init(file: JSONFile<[String: Double]>? = nil) {
        self.file = file
        values = file?.load() ?? [:]
    }

    func set(_ zoom: Double, for host: String) {
        values[host] = zoom == 1 ? nil : zoom
        try? file?.save(values)
    }
}
