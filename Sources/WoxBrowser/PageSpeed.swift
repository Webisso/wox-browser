import SwiftUI
import WebKit

/// Google'ın PageSpeed Insights sitesinde Lighthouse ölçümü; yan panelde gösterilir.
/// Servisin kendisi anahtar istiyor (anahtarsız istek 429 veriyor), sitesi istemiyor.
@Observable
final class PageSpeed: NSObject, WKNavigationDelegate, WKUIDelegate {
    var address = ""
    private(set) var view: WKWebView?
    private(set) var problem: String?
    private(set) var isLoading = false
    @ObservationIgnored var onOpen: (URL) -> Void = { _ in }

    /// Ölçülebilir adres; Google'ın sunucuları açacağı için herkese açık olmalı.
    static func target(_ text: String) -> Result<URL, Problem> {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" "), var c = URLComponents(string: t.contains("://") ? t : "https://" + t),
              ["http", "https"].contains(c.scheme?.lowercased()), let host = c.host, !host.isEmpty else { return .failure(.invalid) }
        if isPrivate(host) { return .failure(.local) }
        // Giriş bilgisi ve sayfa içi konum ölçümü değiştirmez, gönderilmez.
        c.user = nil; c.password = nil; c.fragment = nil
        return c.url.map(Result.success) ?? .failure(.invalid)
    }

    enum Problem: Error {
        case invalid, local
        var text: String {
            switch self {
            case .invalid: "Geçerli bir site adresi yaz, örneğin firma.com."
            case .local: "Bu adres yalnızca senin ağında açılıyor. Ölçümü Google'ın sunucuları yaptığı için site yayında olmalı."
            }
        }
    }

    private static func isPrivate(_ host: String) -> Bool {
        if SiteSecurity.isLocal(host) || !host.contains(".") && !host.contains(":") { return true }
        let p = host.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || p[0] == 192 && p[1] == 168 || p[0] == 172 && (16...31).contains(p[1]) || p[0] == 169 && p[1] == 254
    }

    static func report(_ url: URL) -> URL {
        var c = URLComponents(string: "https://pagespeed.web.dev/analysis")!
        // URLQueryItem "+" ve ";" karakterlerini olduğu gibi bırakır; adresin içindekiler kodlanmalı.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        c.percentEncodedQuery = "url=\(url.absoluteString.addingPercentEncoding(withAllowedCharacters: plain)!)&form_factor=mobile&hl=tr"
        return c.url!
    }

    func start(store: WKWebsiteDataStore) {
        switch Self.target(address) {
        case .failure(let p): problem = p.text
        case .success(let url):
            problem = nil
            let w = view ?? {
                let w = WebEngine.makeWebView(configuration: WebEngine.makeConfiguration(store: store))
                w.navigationDelegate = self
                w.uiDelegate = self
                return w
            }()
            view = w
            isLoading = true
            w.load(URLRequest(url: Self.report(url)))
        }
    }

    /// Adres ekranına döner.
    func reset(_ url: URL? = nil) {
        view?.stopLoading()
        view = nil
        problem = nil
        isLoading = false
        if let url, ["http", "https"].contains(url.scheme?.lowercased()) { address = (try? Self.target(url.absoluteString).get())?.absoluteString ?? url.absoluteString }
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { isLoading = false }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(e) }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { reset(); problem = "Rapor beklenmedik biçimde kapandı. Yeniden dene." }

    private func failed(_ e: Error) {
        isLoading = false
        guard (e as? URLError)?.code != .cancelled, (e as NSError).domain != "WebKitErrorDomain" else { return }
        reset()
        problem = "PageSpeed sitesine ulaşılamadı. Bağlantını denetleyip yeniden dene."
    }

    /// Rapordaki başka sitelere giden bağlantılar sekmede açılır.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard a.navigationType == .linkActivated, a.targetFrame?.isMainFrame == true, let url = a.request.url, url.host() != "pagespeed.web.dev" else { return .allow }
        onOpen(url)
        return .cancel
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = a.request.url, ["http", "https"].contains(url.scheme?.lowercased()) { onOpen(url) }
        return nil
    }
}

struct PageSpeedPanel: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var test = browser.pageSpeed
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if test.view != nil { IconButton("chevron.left", "Başka adres ölç") { test.reset() } }
                Text("Sayfa Hızı").font(.system(size: 13, weight: .medium)).padding(.leading, 6)
                if test.isLoading { ProgressView().controlSize(.small).padding(.leading, 6) }
                Spacer(minLength: 4)
                if let w = test.view {
                    IconButton("arrow.clockwise", "Yeniden ölç", action: start)
                    IconButton("arrow.up.left.and.arrow.down.right", "Sekmede aç") {
                        if let url = w.url { browser.newTab(url: url) }
                        browser.panel = nil
                    }
                }
                IconButton("xmark", "Paneli kapat") { browser.panel = nil }
            }
            .padding(.horizontal, 8).frame(height: 40)
            Divider()
            if let w = test.view { ReportView(view: w) } else {
                VStack(spacing: 14) {
                    Image(systemName: "gauge.with.needle").font(.system(size: 32)).foregroundStyle(.tint)
                    Text("Sayfan ne kadar hızlı?").font(.system(size: 18, weight: .semibold))
                    Text("Lighthouse ile performans, erişilebilirlik ve SEO puanı. Mobil ve masaüstü birlikte ölçülür.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    TextField("Adres", text: $test.address, prompt: Text("firma.com")).textFieldStyle(.roundedBorder).labelsHidden().autocorrectionDisabled().onSubmit(start)
                    if let p = test.problem { Label(p, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange) }
                    Button(action: start) { Text("Ölç").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large)
                    Text("Yukarıdaki adres Google PageSpeed Insights'a gönderilir. Adreste gizli bir bağlantı ya da kod varsa ölçme.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(20).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func start() {
        browser.pageSpeed.onOpen = { [weak browser] in browser?.newTab(url: $0) }
        browser.pageSpeed.start(store: browser.configuration.websiteDataStore)
    }
}

private struct ReportView: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ holder: NSView, context: Context) {
        guard view.superview !== holder else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
    }
}
