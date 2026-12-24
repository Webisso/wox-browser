import AppKit
import WebKit

/// Bir sekmenin WebKit olaylarını karşılar.
final class TabDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    private weak var tab: Tab?

    /// Ekran boyutu görünümündeki ek sayfa: sekmenin durumunu değiştirmez.
    private let isMirror: Bool

    init(tab: Tab, isMirror: Bool = false) {
        self.tab = tab
        self.isMirror = isMirror
    }

    // MARK: Gezinme

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if !isMirror { tab?.navigationStarted() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if !isMirror { tab?.pageReplaced() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !isMirror { tab?.pageFinished() }
    }

    func formEdited(in frame: WKFrameInfo, of webView: WKWebView) { tab?.formEdited(in: frame, of: webView) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if !isMirror { tab?.navigationFailed(error) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if !isMirror { tab?.navigationFailed(error) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if isMirror { webView.reload() } else { tab?.processCrashed() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .allow }

        // mailto:, tel: gibi adresler: yalnızca kullanıcı tıkladıysa ilgili uygulamaya devret.
        let ownSchemes: Set = ["about", "blob", "data", "javascript"]
        if !ownSchemes.contains(scheme), !WKWebView.handlesURLScheme(scheme) {
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            return .cancel
        }
        if action.shouldPerformDownload {
            tab?.browser?.message = Self.noDownloads
            return .cancel
        }
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command) {
            tab?.browser?.newTab(url: url, select: false)
            return .cancel
        }
        // Aynada tıklanan bağlantı bütün boyutlarda açılsın.
        if isMirror, action.navigationType == .linkActivated, action.targetFrame?.isMainFrame == true {
            tab?.load(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        if response.isForMainFrame { tab?.browser?.message = Self.noDownloads }
        return .cancel
    }

    private static let noDownloads = "Bu bağlantı bir dosya. İndirme özelliği bu sürümde yok."

    // MARK: Yeni pencere isteyen sayfalar yeni sekmede açılır

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // WebKit sayfayı bu görünüme kendisi yükler; aynı configuration kullanılmak zorunda.
        let new = WebEngine.makeWebView(configuration: configuration)
        tab?.browser?.adopt(new, url: action.request.url)
        return new
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab, !isMirror { tab.browser?.close(tab) }
    }

    // MARK: Sayfa pencereleri (alert, confirm, prompt, dosya seçimi)

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        _ = await run(alert(message, frame), for: webView)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let a = alert(message, frame)
        a.addButton(withTitle: "Vazgeç")
        return await run(a, for: webView) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let a = alert(prompt, frame)
        a.addButton(withTitle: "Vazgeç")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.window.initialFirstResponder = field
        return await run(a, for: webView) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        let response: NSApplication.ModalResponse
        if let window = webView.window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = await panel.begin()
        }
        return response == .OK ? panel.urls : nil
    }

    private func alert(_ message: String, _ frame: WKFrameInfo) -> NSAlert {
        let a = NSAlert()
        let host = frame.securityOrigin.host
        a.messageText = host.isEmpty ? "Bu sayfa diyor ki:" : "\(host) diyor ki:"
        a.informativeText = message
        a.addButton(withTitle: "Tamam")
        return a
    }

    private func run(_ alert: NSAlert, for webView: WKWebView) async -> NSApplication.ModalResponse {
        // Arka plandaki bir sekme soru soruyorsa önce o sekmeyi göster.
        if webView.window == nil, let tab { tab.browser?.select(tab) }
        guard let window = webView.window ?? NSApp.mainWindow else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }
}
