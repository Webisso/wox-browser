import Observation
import WebKit

@Observable
final class Tab {
    let webView: WKWebView

    init(url: URL) {
        webView = WebEngine.makeWebView()
        webView.load(URLRequest(url: url))
    }
}
