import AppKit
import Observation
import WebKit

/// Uygulama olarak yüklenmiş site. Oluşturulan `.app`'in Info.plist'inde durur.
struct WebAppInfo: Codable, Equatable, Identifiable {
    static let plistKey = "WoxWebApp"

    let id: String
    var name: String
    var start: URL
    /// Uygulamaya ait adreslerin başı; dışındaki yeni pencereler WoxBrowser'da açılır.
    var scope: URL
    /// Sitenin bildirdiği tema rengi.
    var colorHex: String?
    /// Ayarlarının ve ilk oturumunun durduğu klasör.
    var folder: String
    /// Yükleyen tarayıcının paket kimliği.
    var browserID: String

    var bundleID: String { "\(browserID).webapp.\(id)" }

    /// Bu süreç yüklenmiş bir site olarak mı açıldı?
    static let current = Bundle.main.object(forInfoDictionaryKey: plistKey).flatMap { read($0) }

    static func read(_ value: Any) -> WebAppInfo? { (value as? Data).flatMap { try? JSONDecoder().decode(WebAppInfo.self, from: $0) } }

    func contains(_ url: URL) -> Bool {
        func origin(_ u: URL) -> String { "\(u.scheme?.lowercased() ?? "")://\(u.host()?.lowercased() ?? ""):\(u.port ?? -1)" }
        guard origin(url) == origin(scope) else { return false }
        let base = scope.path(), path = url.path().isEmpty ? "/" : url.path()
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/") || base.isEmpty
    }

    /// Siteler tarayıcıda mı uygulamada mı açıldıklarını böyle anlar. WebKit bunu yalnızca Safari'nin uygulamalarında bildiriyor.
    static let standaloneScript = WKUserScript(source: #"""
        (() => {
          Object.defineProperty(navigator, 'standalone', { get: () => true, configurable: true });
          const real = window.matchMedia.bind(window);
          window.matchMedia = q => real(String(q).replace(/\(\s*display-mode\s*:\s*([\w-]+)\s*\)/gi,
            (_, mode) => mode.toLowerCase() === 'standalone' ? '(min-width: 0px)' : '(min-width: 999999px)'));
        })();
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
}

/// Sayfanın kendini tanıttığı bilgiler (web app manifest); eksikleri sayfanın kendisinden tamamlanır.
struct WebAppManifest: Equatable {
    var name: String
    var start: URL
    var scope: URL
    var colorHex: String?
    /// En uygun olan önde.
    var icons: [URL]

    /// Manifesti olan sayfa mı?
    static let isInstallable = "return location.protocol.startsWith('http') && isSecureContext && !!document.querySelector('link[rel~=\"manifest\" i]')"

    static let page = """
        const size = l => Math.max(0, ...(l.getAttribute('sizes') ?? '').split(/\\s+/).map(s => s === 'any' ? 512 : parseInt(s) || 0));
        const icons = q => [...document.querySelectorAll(q)].filter(l => l.href).sort((a, b) => size(b) - size(a)).map(l => l.href);
        const meta = n => document.querySelector(`meta[name="${n}" i]`)?.content?.trim() || null;
        return { manifest: document.querySelector('link[rel~="manifest" i]')?.href ?? null, title: document.title,
                 name: meta('apple-mobile-web-app-title') ?? meta('application-name') ?? document.querySelector('meta[property="og:site_name"]')?.content ?? null,
                 color: meta('theme-color'), icons: [...icons('link[rel~="apple-touch-icon" i]'), ...icons('link[rel~="icon" i]')] };
        """

    /// - json: manifestin içeriği; yoksa boş.
    static func parse(json: [String: Any], at manifest: URL?, page: URL, details: [String: Any]) -> WebAppManifest {
        func text(_ v: Any?) -> String? { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        func sameOrigin(_ u: URL?) -> URL? { u.flatMap { $0.scheme == page.scheme && $0.host() == page.host() && $0.port == page.port ? $0 : nil } }
        let base = manifest ?? page
        let root = URL(string: "/", relativeTo: page)!.absoluteURL
        // Manifesti olmayan sitede bulunulan sayfa açılır.
        let start = sameOrigin(text(json["start_url"]).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }) ?? page
        var scope = sameOrigin(text(json["scope"]).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }) ?? root
        if !start.path().hasPrefix(scope.path()) { scope = root }

        struct Icon { let url: URL, size: Int, isMask: Bool }
        let listed = (json["icons"] as? [[String: Any]] ?? []).compactMap { i -> Icon? in
            guard let url = text(i["src"]).flatMap({ URL(string: $0, relativeTo: base)?.absoluteURL }) else { return nil }
            let purpose = (text(i["purpose"]) ?? "any").lowercased()
            guard purpose.contains("any") || purpose.contains("maskable") else { return nil }
            let sizes = (text(i["sizes"]) ?? "").lowercased().split(separator: " ").map { $0 == "any" ? 1024 : Int($0.prefix { $0.isNumber }) ?? 0 }
            return Icon(url: url, size: sizes.max() ?? 0, isMask: !purpose.contains("any"))
        }
        // Yeterince büyükler arasında kenarı kırpılmaya göre çizilmemiş olan yeğlenir.
        let sorted = listed.enumerated().sorted { a, b in
            func key(_ e: (offset: Int, element: Icon)) -> (Int, Int, Int) { (min(e.element.size, 512), e.element.isMask ? 0 : 1, -e.offset) }
            return key(a) > key(b)
        }.map(\.element.url)
        let fromPage = (details["icons"] as? [String] ?? []).compactMap { URL(string: $0) }
        let name = text(json["short_name"]) ?? text(json["name"]) ?? text(details["name"]) ?? text(details["title"]) ?? page.host(percentEncoded: false) ?? "Uygulama"
        let color = [text(json["theme_color"]), text(details["color"])].compactMap(\.self).first { $0.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil }
        return WebAppManifest(name: String(name.prefix(60)), start: start, scope: scope, colorHex: color, icons: sorted + fromPage)
    }

    static func load(from webView: WKWebView) async -> WebAppManifest? {
        guard let page = webView.url, ["http", "https"].contains(page.scheme?.lowercased()) else { return nil }
        let details = try? await webView.callAsyncJavaScript(Self.page, contentWorld: PageWatch.world) as? [String: Any]
        let manifest = (details?["manifest"] as? String).flatMap { URL(string: $0) }
        var json: [String: Any] = [:]
        if let manifest, let data = await fetch(manifest, in: webView) { json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }
        return parse(json: json, at: manifest, page: page, details: details ?? [:])
    }

    /// Önce sayfanın içinden (oturumuyla), izin vermezse çerezsiz bağlantıyla indirir.
    static func fetch(_ url: URL, in webView: WKWebView) async -> Data? {
        guard ["http", "https", "data"].contains(url.scheme?.lowercased()) else { return nil }
        let js = """
            const r = await fetch(url, { credentials: 'include', signal: AbortSignal.timeout(8000) });
            if (!r.ok) return null;
            const b = await r.blob();
            if (b.size > 5000000) return null;
            return await new Promise(done => { const f = new FileReader(); f.onload = () => done(f.result.split(',')[1] ?? null); f.onerror = () => done(null); f.readAsDataURL(b); });
            """
        if let text = try? await webView.callAsyncJavaScript(js, arguments: ["url": url.absoluteString], contentWorld: PageWatch.world) as? String,
           let data = Data(base64Encoded: text) { return data }
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: URLRequest(url: url, timeoutInterval: 8)),
              data.count < 5_000_000, (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { return nil }
        return data
    }

    static func icon(_ list: [URL], in webView: WKWebView) async -> NSImage? {
        for url in list.prefix(4) {
            if let data = await fetch(url, in: webView), let image = NSImage(data: data), image.isValid, image.size.width > 0 { return image }
        }
        return nil
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

/// Sitenin kendi "Yükle" düğmesi: Chrome'daki `beforeinstallprompt` olayı. Sayfa yalnızca bize haber verir, soruyu biz gösteririz.
enum InstallPrompt {
    static func install(on controller: WKUserContentController) { controller.add(Handler(), contentWorld: PageWatch.world, name: "woxInstall") }

    static let scripts = [
        WKUserScript(source: """
            addEventListener('load', () => setTimeout(() => {
              if (!isSecureContext || !document.querySelector('link[rel~="manifest" i]')) return;
              let answer, asked = false;
              const e = new Event('beforeinstallprompt', { cancelable: true });
              e.platforms = ['web'];
              e.userChoice = new Promise(done => answer = done);
              e.prompt = () => {
                if (asked || !navigator.userActivation?.isActive) return Promise.reject(new DOMException('Kullanıcı tıklaması gerekir', 'NotAllowedError'));
                asked = true;
                const end = outcome => () => { asked = false; answer({ outcome, platform: 'web' }); if (outcome === 'accepted') dispatchEvent(new Event('appinstalled')); };
                document.addEventListener('wox-install-yes', end('accepted'), { once: true });
                document.addEventListener('wox-install-no', end('dismissed'), { once: true });
                document.dispatchEvent(new Event('wox-install'));
                return e.userChoice;
              };
              dispatchEvent(e);
            }, 300));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page),
        WKUserScript(source: """
            document.addEventListener('wox-install', () => { if (navigator.userActivation?.isActive) webkit.messageHandlers.woxInstall.postMessage(null); });
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: PageWatch.world),
    ]

    private final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let webView = message.webView, let delegate = webView.navigationDelegate as? TabDelegate else { return }
            Task {
                let done = await delegate.installRequested()
                _ = try? await webView.callAsyncJavaScript("document.dispatchEvent(new Event(name))", arguments: ["name": done ? "wox-install-yes" : "wox-install-no"],
                                                           contentWorld: PageWatch.world)
            }
        }
    }
}
