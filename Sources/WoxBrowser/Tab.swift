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
    private(set) var url: URL? { didSet { if url != oldValue { browser?.sessionChanged() } } }
    private(set) var title = "" { didSet { if title != oldValue { browser?.sessionChanged() } } }
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var failure: Failure?
    private var historyBack = false
    private var historyForward = false

    @ObservationIgnored weak var browser: Browser?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var delegate: TabDelegate?

    init(url: URL? = nil, title: String = "") {
        self.url = url
        self.title = title
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host(percentEncoded: false) ?? url?.absoluteString ?? "Yeni Sekme"
    }

    // MARK: Gezinme

    func load(_ url: URL) {
        self.url = url
        failure = nil
        if webView == nil { attach(WebEngine.makeWebView()) }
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

    func stop() { webView?.stopLoading() }

    // MARK: WKWebView bağlantısı

    func attach(_ webView: WKWebView) {
        let delegate = TabDelegate(tab: self)
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
        self.delegate = delegate
        self.webView = webView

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
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        delegate = nil
        isLoading = false
        historyBack = false
        historyForward = false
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

    func processCrashed() {
        failure = Failure(url: url, message: "Sayfa beklenmedik şekilde kapandı.")
    }
}
