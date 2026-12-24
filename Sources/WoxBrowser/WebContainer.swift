import SwiftUI
import WebKit

/// Bir WKWebView'i taşıyan kutu. Web Denetçisi pencereye yapıştırıldığında bu kutuya eklenir;
/// böylece sekme değişince denetçi de kendi sayfasıyla birlikte gidip gelir.
final class PageBox: NSView {
    private(set) weak var webView: WKWebView?

    init(_ webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        webView.frame = bounds
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
    }

    required init?(coder: NSCoder) { fatalError("Kullanılmıyor") }
}

/// Verilen sayfayı gösterir.
struct WebContainer: NSViewRepresentable {
    let page: PageBox?

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ holder: Holder, context: Context) { holder.show(page) }

    final class Holder: NSView {
        private weak var current: PageBox?

        func show(_ page: PageBox?) {
            guard page !== current else { return }
            if current?.superview === self { current?.removeFromSuperview() }
            current = page
            guard let page else { return }
            page.frame = bounds
            page.autoresizingMask = [.width, .height]
            addSubview(page)
            // Kullanıcı o sırada bir yere yazıyorsa odağı çalma.
            if !(window?.firstResponder is NSText) { window?.makeFirstResponder(page.webView) }
        }
    }
}
