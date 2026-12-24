import SwiftUI
import WebKit

/// Seçili sekmenin WKWebView'ini gösterir.
struct WebContainer: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ holder: Holder, context: Context) { holder.show(webView) }

    final class Holder: NSView {
        private weak var current: WKWebView?

        func show(_ webView: WKWebView) {
            // superview'e bakmıyoruz: tam ekran videoda WebKit görünümü geçici olarak taşır.
            guard webView !== current else { return }
            current?.removeFromSuperview()
            current = webView
            webView.frame = bounds
            webView.autoresizingMask = [.width, .height]
            addSubview(webView)
        }
    }
}
