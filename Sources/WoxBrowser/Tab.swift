import AppKit
import Observation
import Security
import WebKit

/// Tek bir sekme. `webView` yoksa sekme boştur ya da uykudadır.
@Observable
final class Tab: Identifiable {
    struct Failure {
        let url: URL?
        let problem: PageProblem
        /// Teknik ad ve numara; aramak isteyenler için.
        let code: String
        var certificates: [Certificate] = []
    }

    let id = UUID()
    private(set) var webView: WKWebView?
    private(set) var page: PageBox?
    /// WebKit yerine Hızlı Bakış ile gösterilen dosya.
    private(set) var previewFile: URL?
    /// Ekran boyutu görünümünde seçili boyutlar; boşsa normal görünüm.
    private(set) var devices: [Device] = []
    /// İlk boyut asıl sayfadır, kalanların her biri için bir ayna vardır.
    private(set) var mirrors: [Mirror] = []
    private(set) var url: URL? { didSet { if url != oldValue { browser?.sessionChanged() } } }
    private(set) var title = "" { didSet { if title != oldValue { browser?.sessionChanged() } } }
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var failure: Failure? { didSet { updateSecurity() } }
    private(set) var security = SiteSecurity.hidden
    /// Sayfa kendini uygulama olarak tanıtıyor (manifesti var).
    private(set) var isInstallable = false
    private var historyBack = false
    private var historyForward = false

    /// Bulunduğu sekme grubu.
    var groupID: TabGroup.ID?

    /// En son seçili olduğu (ya da ses çaldığı/formu dolu görüldüğü) an.
    @ObservationIgnored var lastUsed = Date.now
    /// Kullanıcının yazı yazdığı alt çerçeveler (iframe).
    @ObservationIgnored private var editedFrames: [(webView: WKWebView, frame: WKFrameInfo)] = []
    @ObservationIgnored private var skipsNextVisit = false
    @ObservationIgnored private var isCheckingSleep = false

    /// Yazılıp henüz açılmamış metin; başka sekmeye gidip dönünce kutuda durur.
    enum DraftPlace { case address, startPage }
    @ObservationIgnored var drafts: [DraftPlace: String] = [:]

    /// Bir sayfanın açtığı pencere; kullanıcının açtığı sekme değil.
    @ObservationIgnored var openedByPage = false
    /// Uygulama açma sorusu ekranda mı ve en son ne zaman yanıtlandı?
    @ObservationIgnored var isAskingForApp = false
    @ObservationIgnored var lastAppRequest: Date?

    @ObservationIgnored weak var browser: Browser?
    let assist = PasswordAssist()
    /// SSH sekmesinin bağlantısı; sekme başka pencereye taşınsa da sürer.
    private(set) var terminal: SSHSession?
    /// Veritabanı sekmesinin bağlantısı, açık tabloları ve sorguları.
    private(set) var database: SQLSession?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var delegate: TabDelegate?

    /// Geri açılan sekmenin WebKit durumu; ilk yüklenişte kullanılır.
    @ObservationIgnored private var pendingState: Any?

    init(url: URL? = nil, title: String = "", state: Any? = nil) {
        pendingState = state
        self.url = url
        self.title = title
        assist.tab = self
    }

    var isSleeping: Bool { webView == nil && url != nil && internalPage == nil && previewFile == nil }
    var internalPage: InternalPage? { InternalPage(url) }

    var displayTitle: String {
        if !title.isEmpty { return title }
        if let url, url.isFileURL { return url.lastPathComponent }
        return url?.host(percentEncoded: false) ?? url?.absoluteString ?? "Yeni Sekme"
    }

    // MARK: Gezinme

    func load(_ url: URL) {
        drafts = [:]
        let wasOwnPage = internalPage != nil || previewFile != nil
        pendingState = nil
        previewFile = nil
        if let old = terminal, InternalPage.sshID(url) != old.server.id {
            old.end()
            terminal = nil
        }
        if let old = database, InternalPage.sqlID(url) != old.server.id {
            old.end()
            database = nil
        }
        if let page = InternalPage(url) {
            discardWebView()
            devices = []
            failure = nil
            self.url = InternalPage.clean(url)
            title = InternalPage.title(url) ?? page.title
            updateSecurity()
            return
        }
        if wasOwnPage { title = "" }
        if url.isFileURL, LocalFile.kind(url) == .preview {
            discardWebView()
            devices = []
            failure = nil
            previewFile = url
            self.url = url
            title = url.lastPathComponent
            updateSecurity()
            return
        }
        self.url = url
        if PageProblem.isBlockedPort(url) { return portBlocked(url) }
        failure = nil
        if webView == nil {
            guard let browser else { return }
            attach(WebEngine.makeWebView(configuration: browser.configuration))
        }
        if let webView { Self.open(url, in: webView) }
        syncMirrors()
    }

    /// Adresteki sunucunun terminali; sunucu silinmişse nil. Kendiliğinden bağlanmaz.
    @discardableResult
    func openTerminal() -> SSHSession? {
        if let terminal { return terminal }
        guard let browser, let server = InternalPage.sshID(url).flatMap(browser.ssh.item) else { return nil }
        let new = SSHSession(server: server, store: browser.ssh)
        new.onOpen = { [weak self] in self?.browser?.newTab(url: $0) }
        terminal = new
        rename(server.displayName)
        return new
    }

    /// Adresteki sunucunun çalışma alanı; sunucu silinmişse nil. Kendiliğinden bağlanmaz.
    @discardableResult
    func openDatabase() -> SQLSession? {
        if let database { return database }
        guard let browser, let server = InternalPage.sqlID(url).flatMap(browser.sql.item) else { return nil }
        let new = SQLSession(server: server, store: browser.sql, ssh: browser.ssh)
        database = new
        rename(server.displayName)
        return new
    }

    /// Sekme kapanırken bağlantıyı bırakır.
    func endSessions() {
        terminal?.end()
        database?.end()
    }

    /// Uykudaki sekmeyi adresinden yeniden yükler.
    func wake() {
        if webView == nil, let url {
            skipsNextVisit = internalPage == nil      // uyanma yeni bir ziyaret değildir
            let kept = drafts
            if !restoreState() { load(url) }
            drafts = kept
            if webView == nil { skipsNextVisit = false }
        }
    }

    /// Sekme kapanırken saklanan geri/ileri geçmişi. Yalnızca web sayfaları için.
    var savedState: Any? {
        guard let webView else { return pendingState }
        return failure == nil && ["http", "https"].contains(webView.url?.scheme) && webView.url == url ? webView.interactionState : nil
    }

    private func restoreState() -> Bool {
        guard let state = pendingState, let browser else { return false }
        pendingState = nil
        let w = WebEngine.makeWebView(configuration: browser.configuration)
        attach(w)
        w.interactionState = state
        if w.backForwardList.currentItem != nil { return true }
        discardWebView()
        return false
    }

    /// Hata ekranındayken "geri", hatadan önceki sayfaya döner.
    private var pageUnderFailure: URL? {
        if case .http = failure?.problem { return nil }      // hata veren sayfa zaten yüklendi
        return failure == nil ? nil : webView?.url
    }
    /// WebKit bizim verdiğimiz metni geçmişine yazmaz; "geri" altındaki sayfaya dönsün.
    private var pageUnderText: URL? {
        guard let url, url.isFileURL, let item = webView?.backForwardList.currentItem?.url, item != url else { return nil }
        return item
    }
    var canGoBack: Bool { historyBack || pageUnderFailure != nil || pageUnderText != nil }
    var canGoForward: Bool { historyForward }

    func goBack() {
        if let page = pageUnderFailure {
            failure = nil
            url = page
        } else if let page = pageUnderText {
            load(page)
        } else {
            leaveHTTPError()
            webView?.goBack()
        }
    }

    func goForward() {
        leaveHTTPError()
        webView?.goForward()
    }

    /// Hata açıklaması kalkmadan adres değişikliği dinlenmez.
    private func leaveHTTPError() { if case .http = failure?.problem { failure = nil } }

    func reload() {
        if let terminal { return terminal.restart() }
        if let database { return database.isLive ? database.refresh() : database.restart() }
        if let failed = failure?.url {
            load(failed)
        } else if let url, url.isFileURL, LocalFile.kind(url) != .web {
            load(url)      // dosyanın son hali okunur
        } else if webView?.url != nil {
            webView?.reload()
            mirrors.forEach { $0.webView.reload() }
        } else if let url {
            load(url)
        }
    }

    func reloadIgnoringCache() {
        guard failure == nil, webView?.url != nil else { return reload() }
        webView?.reloadFromOrigin()
        mirrors.forEach { $0.webView.reloadFromOrigin() }
    }

    /// Sitenin kayıtlı yakınlaştırmasını uygular.
    func applyZoom() {
        // Ekran boyutu görünümünde ölçeği DeviceStage belirler.
        if devices.isEmpty { webView?.pageZoom = browser?.zoom(for: url) ?? 1 }
    }

    /// `live`: açık sayfanın renkleri de hemen değişsin. Yeni sayfada bunu eklenen betik yapar.
    func applyDarkPages(live: Bool = false) {
        guard let browser else { return }
        let on = DarkPages.applies(to: url, browser.settings.values)
        for w in [webView].compactMap(\.self) + mirrors.map(\.webView) {
            if live { DarkPages.set(on, in: w) } else { w.appearance = on ? NSAppearance(named: .darkAqua) : nil }
        }
    }

    /// Açık sayfada kopyalama engelini yenilemeden kaldırır ya da geri getirir.
    func applyCopyUnlock() {
        guard let browser else { return }
        let on = CopyUnlock.applies(to: url, browser.settings.values)
        for w in [webView].compactMap(\.self) + mirrors.map(\.webView) { CopyUnlock.set(on, in: w) }
    }

    /// Tarayıcının kendi sayfası sekmedeki adını değiştirir.
    func rename(_ title: String) { if internalPage != nil { self.title = title } }

    // MARK: Ekran boyutları

    func toggle(_ device: Device) {
        let new = devices.contains(device) ? devices.filter { $0 != device } : devices + [device]
        // Son boyut da kapatılırsa normal görünüme dönülür.
        setDevices(Device.allCases.filter(new.contains))
    }

    func setDevices(_ new: [Device]) {
        devices = new
        syncMirrors()
        applyZoom()
    }

    func page(for device: Device) -> PageBox? {
        device == devices.first ? page : mirrors.first { $0.device == device }?.page
    }

    /// Eksik aynaları açar, fazlaları kapatır, hepsini asıl sayfanın adresine getirir.
    private func syncMirrors() {
        guard let browser, webView != nil else { return }
        let wanted = Array(devices.dropFirst())
        for m in mirrors where !wanted.contains(m.device) { drop(m) }
        for d in wanted where !mirrors.contains(where: { $0.device == d }) {
            mirrors.append(Mirror(device: d, tab: self, configuration: browser.configuration))
        }
        guard let url, url.scheme != "about" else { return }
        for m in mirrors where m.webView.url != url {
            Self.open(url, in: m.webView)
        }
        applyDarkPages()
    }

    private static func open(_ url: URL, in webView: WKWebView) {
        if url.isFileURL { LocalFile.load(url, in: webView) } else { webView.load(URLRequest(url: url)) }
    }

    private func drop(_ mirror: Mirror) {
        mirror.discard()
        mirrors.removeAll { $0 === mirror }
        editedFrames.removeAll { $0.webView === mirror.webView }
    }

    func stop() { webView?.stopLoading() }

    // MARK: WKWebView bağlantısı

    func attach(_ webView: WKWebView) {
        let delegate = TabDelegate(tab: self)
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
        self.delegate = delegate
        self.webView = webView
        page = PageBox(webView)
        applyZoom()
        applyDarkPages()

        observers = [
            webView.observe(\.url) { [weak self] w, _ in
                MainActor.assumeIsolated {
                    guard let self, self.failure == nil, let url = w.url else { return }
                    let isNew = self.url != url
                    self.url = url
                    self.updateSecurity()
                    // Asıl sayfa geri giderken aynaları yüklemek WebKit'i yarı yolda takabiliyor; bitince `pageFinished` eşitler.
                    if !w.isLoading { self.syncMirrors() }
                    self.applyDarkPages()
                    // Sayfa yenilenmeden değişen adresler (tek sayfalı uygulamalar).
                    if isNew, !w.isLoading { self.browser?.recordVisit(url, title: self.title) }
                }
            },
            webView.observe(\.serverTrust) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateSecurity() } },
            webView.observe(\.hasOnlySecureContent) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateSecurity() } },
            webView.observe(\.title) { [weak self] w, _ in
                MainActor.assumeIsolated {
                    // Uyanırken yeni başlık gelene kadar eskisi kalsın.
                    guard let self, let title = w.title, !title.isEmpty || !w.isLoading else { return }
                    self.title = title
                    if !w.isLoading, let url = w.url, let browser = self.browser, !browser.isTemporary {
                        browser.history.updateTitle(url, title)
                    }
                }
            },
            webView.observe(\.isLoading) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.isLoading = w.isLoading }
            },
            webView.observe(\.estimatedProgress) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.progress = w.estimatedProgress }
            },
            webView.observe(\.canGoBack) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.historyBack = w.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.historyForward = w.canGoForward }
            },
        ]
    }

    // MARK: Güvenlik

    private func updateSecurity() {
        if let failure {
            let isWeb = ["http", "https"].contains(failure.url?.scheme?.lowercased())
            security = failure.problem == .certificate ? .badCertificate : isWeb ? .neutral : .hidden
            return
        }
        let new = SiteSecurity.of(url, committed: webView?.backForwardList.currentItem?.url, hasCertificate: webView?.serverTrust != nil,
                                  onlySecureContent: webView?.hasOnlySecureContent ?? false)
        if new != security { security = new }
    }

    /// Site, ara ve kök sertifikalar.
    var certificates: [Certificate] {
        if let failure { return failure.certificates }
        return [.secure, .mixed].contains(security) ? Certificate.chain(webView?.serverTrust) : []
    }

    func discardWebView() {
        observers = []
        assist.reset()
        mirrors.forEach(drop)      // `devices` kalır; uyanınca aynı boyutlar geri gelir
        if let webView { Inspector.close(for: webView) }
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        page?.removeFromSuperview()
        page = nil
        webView = nil
        delegate = nil
        editedFrames = []
        isLoading = false
        historyBack = false
        historyForward = false
        isInstallable = false
    }

    // MARK: Uyutma

    /// Adresinden yeniden yüklenebilir mi? (blob:, about: gibi sayfalar yüklenemez.)
    private var canReload: Bool { ["http", "https", "file"].contains(url?.scheme?.lowercased()) }

    /// Meşgul değilse WKWebView'i bellekten bırakır. Emin olunamazsa sekme uyanık kalır.
    func sleepIfIdle() async {
        guard let webView, canReload, !isCheckingSleep else { return }
        isCheckingSleep = true
        defer { isCheckingSleep = false }

        let usedBefore = lastUsed, urlBefore = webView.url
        var busy = await isBusy(webView)
        for m in mirrors where !busy { busy = await isBusy(m.webView) }
        if busy {
            // Ses bitince ya da form gönderilince süre baştan başlasın.
            lastUsed = .now
            return
        }
        // Kontrol sürerken kullanıcı sekmeye dönmüş veya sayfa değişmiş olabilir.
        guard self.webView === webView, browser?.activeID != id,
              lastUsed == usedBefore, webView.url == urlBefore else { return }
        discardWebView()
    }

    private func isBusy(_ webView: WKWebView) async -> Bool {
        if webView.cameraCaptureState != .none || webView.microphoneCaptureState != .none { return true }
        if webView.fullscreenState != .notInFullscreen { return true }
        if Inspector.isVisible(for: webView) { return true }
        if Self.isPlayingAudio(webView) { return true }
        if await webView.requestMediaPlaybackState() == .playing { return true }

        if (try? await webView.callAsyncJavaScript(PictureInPicture.isOn, contentWorld: PageWatch.world) as? Bool) == true { return true }

        // Ana sayfa cevap vermiyorsa bilmiyoruz demektir: uyutma.
        guard let main = try? await webView.callAsyncJavaScript(PageWatch.isDirty, contentWorld: PageWatch.world) as? Bool
        else { return true }
        if main { return true }
        for (owner, frame) in editedFrames where owner === webView {
            // Kaldırılmış çerçeve hata verir; kaybedilecek bir şey kalmamıştır.
            let dirty = try? await webView.callAsyncJavaScript(PageWatch.isDirty, in: frame, contentWorld: PageWatch.world) as? Bool
            if dirty == true { return true }
        }
        return false
    }

    /// Web Audio ile çalan sesi yalnızca WebKit'in belgelenmemiş bu özelliği bildiriyor.
    /// Bir gün kaldırılırsa kontrol sessizce devre dışı kalır; belgeli kontroller çalışmaya devam eder.
    static func isPlayingAudio(_ webView: WKWebView) -> Bool {
        let key = "_isPlayingAudio"
        guard webView.responds(to: Selector((key))) else { return false }
        return webView.value(forKey: key) as? Bool ?? false
    }

    // MARK: TabDelegate'ten gelen olaylar

    /// Adres bir dosya çıktı: önceki sayfanın adresine dön, sırf indirme için açılmış sekmeyi kapat.
    func becameDownload() {
        if let page = webView?.url, webView?.backForwardList.currentItem != nil {
            url = page
        } else if let browser, browser.tabs.count > 1 {
            browser.close(self)
        } else {
            discardWebView()
            url = nil
        }
    }

    func navigationStarted() { failure = nil }

    func navigationFailed(_ error: Error) {
        let e = error as NSError
        // İptal edilen veya bizim durdurduğumuz yüklemeler hata değildir.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }
        let failedURL = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? url
        let list = (e.userInfo["NSErrorPeerCertificateChainKey"] as? [SecCertificate]) ?? []
        let trust = e.userInfo[NSURLErrorFailingURLPeerTrustErrorKey].map { $0 as! SecTrust }
        let chain = Certificate.chain(trust)
        failure = Failure(url: failedURL, problem: PageProblem(e), code: "\(e.domain) \(e.code)", certificates: chain.isEmpty ? Certificate.chain(list) : chain)
        url = failedURL
    }

    /// macOS 26 bu adreslerde hata bildirmeden boş sayfa açıyor; WebKit'e hiç sormadan açıklama gösterilir.
    func portBlocked(_ url: URL) {
        stop()
        self.url = url
        failure = Failure(url: url, problem: .blockedPort, code: "WebKitErrorDomain 103")
    }

    /// Site hata kodunu boş bir sayfayla gönderdi; beyaz ekran yerine açıklama göster.
    func emptyResponse(_ status: Int) { failure = Failure(url: url, problem: .http(status), code: "HTTP \(status)") }

    func pageFinished() {
        guard let webView, let page = webView.url, let browser else { return }
        // Geri dönünce adres ve başlık haberi her macOS sürümünde gelmiyor; aynalar geride kalmasın.
        if failure == nil {
            if url != page { url = page }
            if let t = webView.title, !t.isEmpty, t != title { title = t }
            syncMirrors()
        }
        if skipsNextVisit { skipsNextVisit = false } else { browser.recordVisit(page, title: webView.title ?? "") }
        Task {
            isInstallable = (try? await webView.callAsyncJavaScript(WebAppManifest.isInstallable, contentWorld: PageWatch.world) as? Bool) == true && self.webView === webView
            let found = try? await webView.callAsyncJavaScript(PageWatch.iconURL, contentWorld: PageWatch.world) as? String
            await browser.favicons.fetch(found.flatMap { URL(string: $0) }, for: page)
        }
    }

    func pageReplaced() {
        isInstallable = false
        assist.closeMenu()
        editedFrames.removeAll { $0.webView === webView }
        applyZoom()
        updateSecurity()
    }

    func formEdited(in frame: WKFrameInfo, of webView: WKWebView) {
        if !frame.isMainFrame { editedFrames.append((webView, frame)) }
    }

    func processCrashed() {
        // Görünmeyen sekme sessizce uyur, seçilince yeniden yüklenir.
        if let browser, browser.activeID != id, canReload { return discardWebView() }
        failure = Failure(url: url, problem: .crashed, code: "WebContent kapandı")
    }
}
