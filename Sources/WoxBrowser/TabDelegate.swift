import AppKit
import WebKit

/// Bir sekmenin WebKit olaylarını karşılar.
final class TabDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    private weak var tab: Tab?

    /// Ekran boyutu görünümündeki ek sayfa: sekmenin durumunu değiştirmez.
    private let isMirror: Bool
    private var mainMIMEType: String?
    private var mainStatus = 200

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
        if JSONViewer.isJSON(mainMIMEType), tab?.browser?.settings.values.formatsJSON == true {
            Task { await JSONViewer.show(in: webView) }
        }
        if mainStatus >= 400, !isMirror {
            let status = mainStatus, page = webView.url
            Task { [weak self] in
                let empty = try? await webView.callAsyncJavaScript("return !document.body || (!document.body.children.length && !document.body.textContent.trim())",
                                                                   contentWorld: PageWatch.world) as? Bool
                if empty == true, webView.url == page, !webView.isLoading { self?.tab?.emptyResponse(status) }
            }
        }
        if !isMirror { tab?.pageFinished() }
    }

    /// Sitenin kendi "Yükle" düğmesine basıldı.
    func installRequested() async -> Bool {
        guard !isMirror, let tab, let browser = tab.browser, browser.activeID == tab.id else { return false }
        return await browser.webApps?.install(from: browser) ?? false
    }

    func formEdited(in frame: WKFrameInfo, of webView: WKWebView) { tab?.formEdited(in: frame, of: webView) }

    func passwordForm(_ body: [String: Any], in frame: WKFrameInfo, of webView: WKWebView) {
        if !isMirror { tab?.assist.received(body, in: frame, of: webView) }
    }

    /// Sayfanın konum ve bildirim istekleri (`SiteAPIs`).
    func siteMessage(_ body: [String: Any], in frame: WKFrameInfo, of webView: WKWebView) async -> Any? {
        isMirror ? nil : await tab?.access.message(body, from: frame, of: webView)
    }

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
        guard let url = action.request.url, url.scheme != nil else { return .allow }

        if AppLinks.isExternal(url) {
            openInApp(url, action)
            return .cancel
        }
        if action.shouldPerformDownload { return .download }
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command) {
            if let app = tab?.browser?.webApp { app.openInBrowser(url) } else { tab?.browser?.newTab(url: url, select: false) }
            return .cancel
        }
        if !isMirror, action.targetFrame?.isMainFrame == true, PageProblem.isBlockedPort(url) {
            tab?.portBlocked(url)
            return .cancel
        }
        // Aynada tıklanan bağlantı bütün boyutlarda açılsın.
        if isMirror, action.navigationType == .linkActivated, action.targetFrame?.isMainFrame == true {
            tab?.load(url)
            return .cancel
        }
        return .allow
    }

    private func openInApp(_ url: URL, _ action: WKNavigationAction) {
        guard !isMirror else { return }
        // WebKit, bildirdiğinin aksine kaynak çerçeveyi boş bırakabiliyor.
        let source = (action.value(forKey: "sourceFrame") as? WKFrameInfo)
        let origin = source?.securityOrigin
        let isForeign = source?.isMainFrame == false && origin?.host != tab?.webView?.url?.host()
        tab?.openInApp(url, from: origin, isClick: action.navigationType == .linkActivated && source?.isMainFrame != false, inForeignFrame: isForeign)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // Sunucu "bunu indir" diyorsa, gösterilebilecek bir tür olsa da indir.
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let isAttachment = disposition.lowercased().trimmingCharacters(in: .whitespaces).hasPrefix("attachment")
        if response.canShowMIMEType, !isAttachment {
            if response.isForMainFrame {
                mainMIMEType = response.response.mimeType
                mainStatus = (response.response as? HTTPURLResponse)?.statusCode ?? 200
            }
            return .allow
        }
        // Yerel dosyadaki bağlantı başka bir yerel dosyaya gidiyorsa indirmek yerine göster.
        if let url = response.response.url, url.isFileURL, response.isForMainFrame, LocalFile.kind(url) != .web {
            if !isMirror { tab?.load(url) }
            return .cancel
        }
        // Aynalar aynı dosyayı ikinci kez indirmesin.
        return isMirror ? .cancel : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        tab?.browser?.startDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        tab?.browser?.startDownload(download)
        tab?.becameDownload()
    }

    /// Sağ tık menüsündeki "Resmi İndir" ve "Bağlantılı Dosyayı İndir". Belgelenmemiş bir WebKit çağrısıdır;
    /// kaldırılırsa yalnızca bu iki menü öğesi çalışmaz.
    @objc(_webView:contextMenuDidCreateDownload:)
    func contextMenuDownload(_ webView: WKWebView, download: WKDownload) {
        tab?.browser?.startDownload(download)
    }

    // MARK: Yeni pencere isteyen sayfalar yeni sekmede açılır

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, AppLinks.isExternal(url) {
            openInApp(url, action)
            return nil
        }
        // Yüklü sitede dışarı giden bağlantı tarayıcıda açılır; betikle açılan giriş pencereleri burada kalır.
        if let app = tab?.browser?.webApp, let url = action.request.url, action.navigationType == .linkActivated, !app.contains(url) {
            app.openInBrowser(url)
            return nil
        }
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
        // `Notification.permission`: pencere açılmaz, durum döner.
        if prompt == SiteAPIs.stateQuestion { return isMirror ? "denied" : tab?.access.notificationState(in: frame, of: webView) }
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

    // MARK: Kamera ve mikrofon

    /// WebKit'in her seferinde sorduğu kendi penceresi yerine bizim sorumuz çıkar; karar site başına hatırlanır.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        guard !isMirror, let tab else { return .deny }
        let kinds: [SitePermission] = switch type {
        case .camera: [.camera]
        case .microphone: [.microphone]
        default: [.camera, .microphone]
        }
        return await tab.access.decide(kinds, for: SiteOrigin(origin)) == .allow ? .grant : .deny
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
