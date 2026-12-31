import AppKit
import Observation
import WebKit

/// Bir sekmenin izin işleri: adres çubuğunun altındaki soru, sayfanın konum ve bildirim istekleri.
@Observable
final class SiteAccess {
    /// "Bu site konumunu bilmek istiyor" sorusu.
    struct Prompt: Identifiable, Equatable {
        let id = UUID()
        let origin: SiteOrigin
        let kinds: [SitePermission]
    }

    /// Yanıt bekleyen sorular; ilki ekrandadır.
    private(set) var prompts: [Prompt] = []
    var prompt: Prompt? { prompts.first }

    @ObservationIgnored weak var tab: Tab?
    @ObservationIgnored private var waiters: [Prompt.ID: [CheckedContinuation<SitePermissions.Decision?, Never>]] = [:]
    /// Dosyadan açılan sayfanın kararları saklanmaz; sayfa değişene kadar geçerlidir.
    @ObservationIgnored private var pageDecisions: [SitePermission: SitePermissions.Decision] = [:]
    /// Yanıtlamadan kapatılan sorular; sayfa yenilenene kadar yeniden sorulmaz.
    @ObservationIgnored private var dismissed: Set<String> = []
    @ObservationIgnored private var channels: [String: Channel] = [:]
    @ObservationIgnored private var watches: [String: Task<Void, Never>] = [:]
    /// Gösterilen bildirimler: macOS'teki kimlik → sayfadaki bildirim.
    @ObservationIgnored private var notices: [String: (page: String, id: String)] = [:]
    @ObservationIgnored private var toldSystemDenied: Set<SitePermission> = []

    private var store: SitePermissions? { tab?.browser?.permissions }

    /// Konumu izleyen sayfa uyutulmaz.
    var isWatching: Bool { !watches.isEmpty }
    /// Bildirim izni olan site de uyutulmaz: uyuyan sayfa bildirim gönderemez.
    var canNotify: Bool { SiteOrigin(tab?.webView?.url).map { $0.canRemember && state(.notifications, for: $0) == .allow } ?? false }

    // MARK: Karar

    func state(_ kind: SitePermission, for origin: SiteOrigin) -> SitePermissions.Decision? {
        guard origin.canAsk else { return .block }
        return origin.canRemember ? store?.decision(kind, for: origin.key) : pageDecisions[kind]
    }

    /// Kayıtlı karar yoksa sorar. `nil`: kullanıcı yanıtlamadan kapattı ya da sayfa değişti.
    func decide(_ kinds: [SitePermission], for origin: SiteOrigin) async -> SitePermissions.Decision? {
        guard tab?.browser != nil, origin.canAsk else { return .block }
        let states = kinds.map { state($0, for: origin) }
        if states.contains(.block) { return .block }
        let missing = zip(kinds, states).filter { $0.1 == nil }.map(\.0)
        if missing.isEmpty { return .allow }
        if missing.contains(where: { dismissed.contains(Self.mark($0, origin)) }) { return nil }
        let prompt = prompts.first { $0.origin == origin && $0.kinds == missing } ?? {
            let new = Prompt(origin: origin, kinds: missing)
            prompts.append(new)
            return new
        }()
        return await withCheckedContinuation { waiters[prompt.id, default: []].append($0) }
    }

    /// Sorunun yanıtı; `nil` yanıtlamadan kapatmaktır.
    func answer(_ prompt: Prompt, _ decision: SitePermissions.Decision?) {
        guard let i = prompts.firstIndex(where: { $0.id == prompt.id }) else { return }
        prompts.remove(at: i)
        for kind in prompt.kinds {
            guard let decision else { dismissed.insert(Self.mark(kind, prompt.origin)); continue }
            if prompt.origin.canRemember { store?.set(decision, kind, for: prompt.origin.key) } else { pageDecisions[kind] = decision }
        }
        waiters.removeValue(forKey: prompt.id)?.forEach { $0.resume(returning: decision) }
    }

    private static func mark(_ kind: SitePermission, _ origin: SiteOrigin) -> String { "\(origin.scheme)://\(origin.key) \(kind.rawValue)" }

    /// Sayfa değişti ya da bellekten bırakıldı: yarım kalan her şey biter.
    func reset() {
        let open = prompts
        prompts = []
        for p in open { waiters.removeValue(forKey: p.id)?.forEach { $0.resume(returning: nil) } }
        pageDecisions = [:]
        dismissed = []
        watches.values.forEach { $0.cancel() }
        watches = [:]
        channels.values.forEach { $0.flush() }
        channels = [:]
        notices = [:]
    }

    // MARK: Sayfadan gelenler

    /// Sayfaya eklenen betiğin (`SiteAPIs`) istekleri. Kimin istediğine betiğin söylediği değil, WebKit'in bildirdiği kaynak karar verir.
    func message(_ body: [String: Any], from frame: WKFrameInfo, of webView: WKWebView) async -> Any? {
        guard let type = body["t"] as? String, let page = body["page"] as? String, page.count <= 64 else { return nil }
        let kind = (body["kind"] as? String).flatMap(SitePermission.init(rawValue:))
        let id = String((body["id"] as? String ?? "").prefix(32))
        let exact = body["exact"] as? Bool == true
        switch type {
        case "events":
            return await channel(page).next()
        case "state":
            guard let kind, let origin = await origin(for: kind, frame, webView) else { return "denied" }
            return Self.word(state(kind, for: origin))
        case "allow":
            guard let kind, [.location, .notifications].contains(kind), let origin = await origin(for: kind, frame, webView) else { return "denied" }
            let decision = await decide([kind], for: origin)
            // macOS'in kendi sorusu yanıtlanana kadar sayfa bekletilmez.
            if decision == .allow, kind == .notifications, let store {
                Task { if await !store.canNotify() { tellSystemDenied(.notifications) } }
            }
            return Self.word(decision)
        case "locate":
            guard let origin = await origin(for: .location, frame, webView), state(.location, for: origin) == .allow, let store else {
                return LocationUpdate.error(1, "Konum izni verilmedi")
            }
            for await update in store.locate(exact) {
                if update == .systemDenied { tellSystemDenied(.location) }
                return update.json
            }
            return LocationUpdate.unavailable.json
        case "watch":
            guard !id.isEmpty, watches.count < 20, let origin = await origin(for: .location, frame, webView),
                  await decide([.location], for: origin) == .allow, let store else { return false }
            let key = page + id, channel = channel(page)
            watches[key]?.cancel()
            watches[key] = Task { [weak self] in
                for await update in store.locate(exact) {
                    // Soran sayfa gitmiş (ör. çerçeve kaldırılmış) olabilir.
                    if Task.isCancelled || channel.isAbandoned { break }
                    // İzin bu arada geri alınmış olabilir.
                    guard let self, state(.location, for: origin) == .allow else { break }
                    if update == .systemDenied { tellSystemDenied(.location) }
                    channel.push(update.json.merging(["id": id]) { a, _ in a })
                }
                if !Task.isCancelled { self?.watches[key] = nil }
            }
            return true
        case "unwatch":
            watches.removeValue(forKey: page + id)?.cancel()
        case "notify":
            guard !id.isEmpty, let tab, let store, let origin = await origin(for: .notifications, frame, webView),
                  state(.notifications, for: origin) == .allow else { return "denied" }
            let tag = String((body["tag"] as? String ?? "").prefix(100))
            let native = tag.isEmpty ? "\(tab.id.uuidString)/\(page)/\(id)" : "\(origin.key)#\(tag)"
            let notice = SiteNotice(id: native, site: origin.name, title: String((body["title"] as? String ?? "").prefix(200)),
                                    body: String((body["body"] as? String ?? "").prefix(1000)), isSilent: body["silent"] as? Bool == true)
            notices[native] = (page, id)
            if await store.notify(notice, tab) { return "shown" }
            notices[native] = nil
            tellSystemDenied(.notifications)
            return "failed"
        case "close":
            guard let native = notices.first(where: { $0.value == (page, id) })?.key else { return nil }
            notices[native] = nil
            store?.withdraw(native)
        default: break
        }
        return nil
    }

    /// `Notification.permission`; sayfa yanıtı beklerken durduğu için hemen dönmeli.
    func notificationState(in frame: WKFrameInfo, of webView: WKWebView) -> String {
        let own = SiteOrigin(frame.securityOrigin)
        guard frame.isMainFrame || own == SiteOrigin(webView.url) else { return "denied" }
        return Self.word(state(.notifications, for: own))
    }

    private static func word(_ d: SitePermissions.Decision?) -> String { d == .allow ? "granted" : d == .block ? "denied" : "default" }

    /// İzin kimin adına istenir? Sayfaya gömülü başka site (iframe) bildirim gönderemez;
    /// konumu ancak sayfa ona `allow="geolocation"` ile izin verdiyse, sayfanın adına ister.
    private func origin(for kind: SitePermission, _ frame: WKFrameInfo, _ webView: WKWebView) async -> SiteOrigin? {
        let own = SiteOrigin(frame.securityOrigin)
        if frame.isMainFrame { return own }
        guard let top = SiteOrigin(webView.url) else { return nil }
        if own == top { return top }
        guard kind == .location, own.canAsk else { return nil }
        let delegated = try? await webView.callAsyncJavaScript(Self.delegates, arguments: ["origin": "\(own.scheme)://\(own.key)"], contentWorld: PageWatch.world) as? Bool
        return delegated == true ? top : nil
    }

    private static let delegates = """
        return [...document.querySelectorAll('iframe[allow]')].some(f => {
          if (!/(^|;)\\s*geolocation\\b/.test(f.allow)) return false;
          try { return new URL(f.src, location.href).origin === origin } catch { return false }
        });
        """

    /// Site izinli ama macOS WoxBrowser'a izin vermiyor: nereden açılacağı bir kez söylenir.
    private func tellSystemDenied(_ kind: SitePermission) {
        guard toldSystemDenied.insert(kind).inserted, let browser = tab?.browser else { return }
        let app = browser.webApp?.name ?? "WoxBrowser"
        browser.message = kind == .location
            ? "macOS, \(app) uygulamasının konumunu öğrenmesine izin vermiyor. Sistem Ayarları › Gizlilik ve Güvenlik › Konum Servisleri'nden açabilirsin."
            : "macOS, \(app) uygulamasının bildirim göndermesine izin vermiyor. Sistem Ayarları › Bildirimler'den açabilirsin."
    }

    // MARK: Bildirimler

    /// Bildirime tıklandı: sekmesi öne gelir, sayfadaki `onclick` çalışır.
    func noticeClicked(_ native: String) {
        guard let tab, let browser = tab.browser else { return }
        let window = tab.webView?.window ?? browser.tabs.lazy.compactMap { $0.webView?.window }.first
        if browser.tabs.contains(where: { $0 === tab }) { browser.select(tab) }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if let n = notices[native] { channels[n.page]?.push(["id": n.id, "type": "click"]) }
    }

    func noticeClosed(_ native: String) {
        if let n = notices.removeValue(forKey: native) { channels[n.page]?.push(["id": n.id, "type": "close"]) }
    }

    // MARK: Sayfaya giden olaylar

    private func channel(_ page: String) -> Channel {
        if let c = channels[page] { return c }
        // Çerçeveler gelip gittikçe birikmesin.
        if channels.count >= 50 { channels.filter { $0.value.isAbandoned }.keys.forEach { channels[$0]?.flush(); channels[$0] = nil } }
        let new = Channel()
        channels[page] = new
        return new
    }

    /// Konum güncellemeleri ve bildirim tıklamaları sayfaya böyle ulaşır: sayfa sorar, olay gelene kadar yanıt bekletilir.
    private final class Channel {
        private var events: [[String: Any]] = []
        private var waiter: CheckedContinuation<Void, Never>?
        private var timer: Task<Void, Never>?
        private var lastAsked = Date.now

        /// Sayfa uzun süredir sormuyor: kapanmış ya da başka adrese gitmiş.
        var isAbandoned: Bool { waiter == nil && lastAsked.timeIntervalSinceNow < -90 }

        func push(_ event: [String: Any]) {
            events.append(event)
            if events.count > 50 { events.removeFirst() }
            flush()
        }

        /// Bekleyen soruyu, eldeki olaylarla (yoksa boş) yanıtlar.
        func flush() {
            timer?.cancel()
            timer = nil
            waiter?.resume()
            waiter = nil
        }

        func next() async -> [[String: Any]] {
            lastAsked = .now
            flush()      // önceki soru açıkta kalmasın
            if events.isEmpty {
                await withCheckedContinuation { c in
                    waiter = c
                    // WebKit yanıtsız kalan isteği hata sayar; olay yoksa boş dönülür, sayfa yeniden sorar.
                    timer = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(25))
                        if !Task.isCancelled { self?.flush() }
                    }
                }
                lastAsked = .now
            }
            defer { events = [] }
            return events
        }
    }
}
