import WebKit

/// Bütün sekmelerin paylaştığı WebKit ayarları.
enum WebEngine {
    static let configuration: WKWebViewConfiguration = {
        let c = WKWebViewConfiguration()
        // Bu ek olmadan bazı siteler (ör. Google) tarayıcıyı tanımayıp eski sayfa gösteriyor.
        c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        c.preferences.isElementFullscreenEnabled = true
        // Kullanıcı tıklamadan açılmak istenen pencereleri engelle.
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        PageWatch.install(on: c.userContentController)
        return c
    }()

    static func makeWebView(configuration: WKWebViewConfiguration = configuration) -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: configuration)
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        return w
    }
}
