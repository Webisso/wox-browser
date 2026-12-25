import WebKit

/// Bir profilin sekmelerinin paylaştığı WebKit ayarları.
enum WebEngine {
    static func makeConfiguration(store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        // Bu ek olmadan bazı siteler (ör. Google) tarayıcıyı tanımayıp eski sayfa gösteriyor.
        c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        c.preferences.isElementFullscreenEnabled = true
        // Kullanıcı tıklamadan açılmak istenen pencereleri engelle.
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        // WebKit pencere içinde pencereyi uygulamalarda kapalı tutuyor; açan tercih belgelenmemiş.
        if c.preferences.responds(to: Selector(("_setAllowsPictureInPictureMediaPlayback:"))) {
            c.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        Inspector.enable(on: c)
        PageWatch.install(on: c.userContentController)
        return c
    }

    static func makeWebView(configuration: WKWebViewConfiguration) -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: configuration)
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        w.isInspectable = true
        return w
    }
}
