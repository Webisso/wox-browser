import WebKit

/// Web Denetçisi. Safari'nin Geliştir menüsü için belgeli `isInspectable` yeterli;
/// sağ tık menüsü ve kısayol WebKit'in belgelenmemiş özelliklerini kullanır, yoksa sessizce kapanır.
enum Inspector {
    static func enable(on configuration: WKWebViewConfiguration) {
        // Bu tercih sağ tık menüsüne "Öğeyi Denetle"yi ekler.
        if configuration.preferences.responds(to: Selector(("_developerExtrasEnabled"))) {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
    }

    private static func object(_ webView: WKWebView) -> NSObject? {
        guard webView.responds(to: Selector(("_inspector"))) else { return nil }
        return webView.value(forKey: "_inspector") as? NSObject
    }

    static func isAvailable(for webView: WKWebView) -> Bool {
        object(webView)?.responds(to: Selector(("show"))) == true
    }

    static func isVisible(for webView: WKWebView) -> Bool {
        guard let i = object(webView), i.responds(to: Selector(("isVisible"))) else { return false }
        return i.value(forKey: "isVisible") as? Bool ?? false
    }

    static func toggle(for webView: WKWebView) {
        let action = Selector((isVisible(for: webView) ? "close" : "show"))
        if let i = object(webView), i.responds(to: action) { i.perform(action) }
    }

    static func close(for webView: WKWebView) {
        if isVisible(for: webView) { toggle(for: webView) }
    }
}
