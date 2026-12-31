import Network
import WebKit

/// VPN açılıp kapanınca siteleri yeni yola geçirir. WebKit açık bağlantıları eski yolda kullanmayı sürdürüyor;
/// site bu yüzden VPN'e rağmen gerçek IP adresini görüyordu.
enum RouteWatch {
    nonisolated static let direct = "doğrudan"

    /// Trafiğin çıktığı VPN tüneli ya da `direct`; çevrimdışıyken boş.
    static func routes() -> AsyncStream<String> {
        AsyncStream { c in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                // Bazı VPN'ler ilk arayüzü değiştirmez, yalnızca yönlendirme ekler.
                let names = [path.availableInterfaces.first?.name, LocalNetwork.routeInterface()].compactMap(\.self)
                c.yield(path.status == .satisfied ? names.first(where: LocalNetwork.isTunnel) ?? direct : "")
            }
            c.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "ag-yolu"))
        }
    }

    static func follow(_ routes: AsyncStream<String>, onChange: () async -> Void) async {
        var last: String?
        for await route in routes where !route.isEmpty && route != last {
            if last != nil { await onChange() }
            last = route
        }
    }

    /// Süren indirme varsa bitmesini bekler, sonra bağlantıları yeniler.
    static func renew(_ browsers: () -> [Browser]) async {
        while browsers().contains(where: { !$0.downloads.running.isEmpty }) { try? await Task.sleep(for: .seconds(1)) }
        let open = browsers()
        let stores = Dictionary(open.map(\.configuration.websiteDataStore).map { (ObjectIdentifier($0), $0) }) { a, _ in a }
        await dropConnections(of: Array(stores.values), pages: open.flatMap(\.tabs).compactMap(\.webView))
    }

    /// WebKit'in bütün bağlantılarını kapatır. HTTP/2 ve HTTP/3 bağlantılarını bıraktıran belgelenmiş bir yol yok:
    /// vekil ayarını yeniden yazmak yalnızca HTTP/1.1'de işe yarıyor. Bu yüzden ağ süreci yenilenir;
    /// onunla silinen oturum çerezleri ve sekme depoları (sessionStorage) geri konur.
    static func dropConnections(of stores: [WKWebsiteDataStore], pages: [WKWebView]) async {
        let terminate = Selector(("_terminateNetworkProcess"))
        guard let first = stores.first, first.responds(to: terminate) else { return }
        var tabs: [(page: WKWebView, url: URL?, saved: String)] = []
        for p in pages {
            let js = "return sessionStorage.length ? JSON.stringify(Object.entries(sessionStorage)) : ''"
            // Süreci takılmış bir sayfa öbürlerini bekletmesin.
            if let s = await script(js, [:], in: p, limit: .seconds(1)), !s.isEmpty { tabs.append((p, p.url, s)) }
        }
        await flush(first)
        var cookies: [(store: WKHTTPCookieStore, list: [HTTPCookie])] = []
        for s in stores { cookies.append((s.httpCookieStore, await s.httpCookieStore.allCookies())) }

        first.perform(terminate)
        // Beklemeden: sayfaların istekleri yeni sürece çerezlerden önce ulaşmasın.
        for (store, list) in cookies { for c in list where c.isSessionOnly { store.setCookie(c, completionHandler: nil) } }
        // Sayfa, sürecin değiştiğini öğrenene kadar deposunu eski kopyadan okur; o ana yazılan kaybolur.
        for wait in tabs.isEmpty ? [] : [300, 700] {
            try? await Task.sleep(for: .milliseconds(wait))
            for t in tabs where t.page.url == t.url {
                let js = "for (const [k, v] of JSON.parse(saved)) if (sessionStorage.getItem(k) === null) sessionStorage.setItem(k, v); return ''"
                _ = await script(js, ["saved": t.saved], in: t.page, limit: .seconds(1))
            }
        }
        // Diske henüz yazılmamış kalıcı çerezler.
        for (store, list) in cookies {
            let key = { (c: HTTPCookie) in [c.domain, c.path, c.name] }
            let kept = Set(await store.allCookies().map(key))
            for c in list where !c.isSessionOnly && !kept.contains(key(c)) { await store.setCookie(c) }
        }
    }

    private static func script(_ js: String, _ arguments: [String: Any], in page: WKWebView, limit: Duration) async -> String? {
        await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            var waiting: CheckedContinuation<String?, Never>? = c
            func answer(_ s: String?) { waiting?.resume(returning: s); waiting = nil }
            page.callAsyncJavaScript(js, arguments: arguments, in: nil, in: .defaultClient) { r in answer((try? r.get()) as? String) }
            Task { try? await Task.sleep(for: limit); answer(nil) }
        }
    }

    /// Bekleyen çerez ve depo yazmalarını diske geçirir.
    private static func flush(_ store: WKWebsiteDataStore) async {
        let selector = Selector(("_sendNetworkProcessPrepareToSuspend:"))
        let resume = Selector(("_sendNetworkProcessDidResume"))
        guard store.responds(to: selector), store.responds(to: resume) else { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var waiting: CheckedContinuation<Void, Never>? = c
            func done() { waiting?.resume(); waiting = nil }
            typealias Call = @convention(c) (AnyObject, Selector, @escaping @convention(block) () -> Void) -> Void
            unsafeBitCast(store.method(for: selector), to: Call.self)(store, selector) { done() }
            Task { try? await Task.sleep(for: .seconds(2)); done() }
        }
        // Yoksa WebKit yeni süreci de uykuda sayıyor.
        store.perform(resume)
    }
}
