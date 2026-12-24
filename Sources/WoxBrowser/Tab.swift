import Observation
import WebKit

/// Tek bir sekme. `webView` yoksa sekme boştur ya da uykudadır.
@Observable
final class Tab: Identifiable {
    struct Failure {
        let url: URL?
        let message: String
    }

    let id = UUID()
    private(set) var webView: WKWebView?
    private(set) var page: PageBox?
    private(set) var url: URL? { didSet { if url != oldValue { browser?.sessionChanged() } } }
    private(set) var title = "" { didSet { if title != oldValue { browser?.sessionChanged() } } }
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var failure: Failure?
    private var historyBack = false
    private var historyForward = false

    /// En son seçili olduğu (ya da ses çaldığı/formu dolu görüldüğü) an.
    @ObservationIgnored var lastUsed = Date.now
    /// Kullanıcının yazı yazdığı alt çerçeveler (iframe).
    @ObservationIgnored private var editedFrames: [WKFrameInfo] = []
    @ObservationIgnored private var isCheckingSleep = false

    @ObservationIgnored weak var browser: Browser?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var delegate: TabDelegate?

    init(url: URL? = nil, title: String = "") {
        self.url = url
        self.title = title
    }

    var isSleeping: Bool { webView == nil && url != nil }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host(percentEncoded: false) ?? url?.absoluteString ?? "Yeni Sekme"
    }

    // MARK: Gezinme

    func load(_ url: URL) {
        self.url = url
        failure = nil
        if webView == nil {
            guard let browser else { return }
            attach(WebEngine.makeWebView(configuration: browser.configuration))
        }
        if url.isFileURL {
            webView?.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView?.load(URLRequest(url: url))
        }
    }

    /// Uykudaki sekmeyi adresinden yeniden yükler.
    func wake() {
        if webView == nil, let url { load(url) }
    }

    /// Hata ekranındayken "geri", hatadan önceki sayfaya döner.
    private var pageUnderFailure: URL? { failure == nil ? nil : webView?.url }
    var canGoBack: Bool { historyBack || pageUnderFailure != nil }
    var canGoForward: Bool { historyForward }

    func goBack() {
        if let page = pageUnderFailure {
            failure = nil
            url = page
        } else {
            webView?.goBack()
        }
    }

    func goForward() { webView?.goForward() }

    func reload() {
        if let failed = failure?.url {
            load(failed)
        } else if webView?.url != nil {
            webView?.reload()
        } else if let url {
            load(url)
        }
    }

    func reloadIgnoringCache() {
        if failure == nil, webView?.url != nil { webView?.reloadFromOrigin() } else { reload() }
    }

    /// Sitenin kayıtlı yakınlaştırmasını uygular.
    func applyZoom() { webView?.pageZoom = browser?.zoom(for: url) ?? 1 }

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

        observers = [
            webView.observe(\.url) { [weak self] w, _ in
                MainActor.assumeIsolated {
                    guard let self, self.failure == nil, let url = w.url else { return }
                    self.url = url
                }
            },
            webView.observe(\.title) { [weak self] w, _ in
                MainActor.assumeIsolated {
                    // Uyanırken yeni başlık gelene kadar eskisi kalsın.
                    guard let self, let title = w.title, !title.isEmpty || !w.isLoading else { return }
                    self.title = title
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

    func discardWebView() {
        observers = []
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
        if await isBusy(webView) {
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

        // Ana sayfa cevap vermiyorsa bilmiyoruz demektir: uyutma.
        guard let main = try? await webView.callAsyncJavaScript(PageWatch.isDirty, contentWorld: PageWatch.world) as? Bool
        else { return true }
        if main { return true }
        for frame in editedFrames {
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

    func navigationStarted() { failure = nil }

    func navigationFailed(_ error: Error) {
        let e = error as NSError
        // İptal edilen veya bizim durdurduğumuz yüklemeler hata değildir.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }
        let failedURL = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? url
        failure = Failure(url: failedURL, message: e.localizedDescription)
        url = failedURL
    }

    func pageFinished() {
        guard let webView, let page = webView.url, let browser else { return }
        Task {
            let found = try? await webView.callAsyncJavaScript(PageWatch.iconURL, contentWorld: PageWatch.world) as? String
            await browser.favicons.fetch(found.flatMap { URL(string: $0) }, for: page)
        }
    }

    func pageReplaced() {
        editedFrames = []
        applyZoom()
    }

    func formEdited(in frame: WKFrameInfo) {
        if !frame.isMainFrame { editedFrames.append(frame) }
    }

    func processCrashed() {
        // Görünmeyen sekme sessizce uyur, seçilince yeniden yüklenir.
        if let browser, browser.activeID != id, canReload { return discardWebView() }
        failure = Failure(url: url, message: "Sayfa beklenmedik şekilde kapandı.")
    }
}
