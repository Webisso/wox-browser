import AppKit
import Observation
import WebKit

/// Bir sekmenin şifre yardımcısı: kutunun altındaki hesap listesi ve "kaydedilsin mi" sorusu.
@Observable
final class PasswordAssist {
    struct Menu {
        let site: String
        let items: [SavedPassword]
        /// Kutunun pencere içindeki yeri (sol üstten).
        let field: CGRect
        var index = -1
        let frame: WKFrameInfo
        weak var webView: WKWebView?
    }

    struct Offer: Identifiable, Equatable {
        let id = UUID()
        let site: String
        var user: String
        let password: String
        /// Aynı hesabın şifresi zaten kayıtlı.
        let isUpdate: Bool
    }

    private struct Attempt { let site: String, user: String, password: String }

    private(set) var menu: Menu?
    var offer: Offer?
    @ObservationIgnored weak var tab: Tab?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// İki adımlı girişin ilk adımında yazılan ad.
    @ObservationIgnored private var firstStep: (site: String, user: String, date: Date)?
    /// Bizim doldurduğumuz şifre yeniden sorulmasın.
    @ObservationIgnored private var filled: Attempt?

    private var store: PasswordStore? { tab?.browser?.passwords }

    // MARK: Sayfadan gelenler

    func received(_ body: [String: Any], in frame: WKFrameInfo, of webView: WKWebView) {
        guard let store, let site = PasswordSite.key(frame.securityOrigin) else { return }
        let index = body["index"] as? Int ?? -1
        switch body["t"] as? String {
        case "open":
            let items = store.items(for: site)
            guard !items.isEmpty, let field = place(body, frame, webView) else { return closeMenu() }
            menu = Menu(site: site, items: items, field: field, frame: frame, webView: webView)
            tellPage(items.count)
        case "close": menu = nil
        case "move": if menu?.items.indices.contains(index) == true { menu?.index = index }
        case "pick": if let item = menu?.items[safe: index] { pick(item) }
        case "user":
            if let user = body["user"] as? String { firstStep = (site, user, .now) }
        case "login":
            guard let password = body["password"] as? String, !password.isEmpty else { return }
            var user = body["user"] as? String ?? ""
            if user.isEmpty, let f = firstStep, f.site == site, f.date.timeIntervalSinceNow > -300 { user = f.user }
            watch(Attempt(site: site, user: user, password: password), in: frame, of: webView)
        default: break
        }
    }

    /// Gömülü çerçevenin sayfadaki yeri bilinmez; liste farenin olduğu yerde açılır.
    private func place(_ body: [String: Any], _ frame: WKFrameInfo, _ webView: WKWebView) -> CGRect? {
        guard let content = webView.window?.contentView else { return nil }
        let area = content.convert(webView.bounds, from: webView)
        guard frame.isMainFrame else {
            let p = content.convert(webView.window!.mouseLocationOutsideOfEventStream, from: nil)
            return area.contains(p) ? CGRect(x: p.x - 20, y: p.y - 12, width: 280, height: 24) : nil
        }
        func n(_ key: String) -> Double { (body[key] as? NSNumber)?.doubleValue ?? 0 }
        let z = webView.pageZoom
        let r = content.convert(CGRect(x: n("x") * z, y: n("y") * z, width: n("w") * z, height: n("h") * z), from: webView)
        return r.intersects(area) ? r : nil
    }

    private func tellPage(_ count: Int) {
        guard let menu, let webView = menu.webView else { return }
        webView.callAsyncJavaScript(PasswordForms.setMenu, arguments: ["count": count], in: menu.frame, in: PageWatch.world, completionHandler: nil)
    }

    func closeMenu() {
        guard menu != nil else { return }
        tellPage(0)
        menu = nil
    }

    // MARK: Doldurma

    func pick(_ item: SavedPassword) {
        guard let menu, let webView = menu.webView, item.site == menu.site else { return }
        closeMenu()
        Task { await fill(item, in: menu.frame, of: webView) }
    }

    private func fill(_ item: SavedPassword, in frame: WKFrameInfo, of webView: WKWebView) async {
        guard let store else { return }
        do {
            let password = try await store.password(of: item)
            let o = frame.securityOrigin
            filled = Attempt(site: item.site, user: item.user, password: password)
            _ = try? await webView.callAsyncJavaScript(PasswordForms.fill, arguments: [
                "scheme": o.protocol, "host": o.host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), "port": o.port,
                "user": item.user, "password": password,
            ], in: frame, contentWorld: PageWatch.world)
        } catch PasswordProblem.cancelled {
        } catch { tab?.browser?.message = error.localizedDescription }
    }

    // MARK: Kaydetme

    /// Şifre kutusu ortadan kalkarsa giriş başarılı sayılır; hâlâ duruyorsa şifre yanlış olabilir, sorulmaz.
    private func watch(_ a: Attempt, in frame: WKFrameInfo, of webView: WKWebView) {
        guard wants(a) != nil else { return }
        waiting?.cancel()
        waiting = Task { [weak self, weak webView] in
            var gone = 0
            for _ in 0..<50 {
                guard (try? await Task.sleep(for: .milliseconds(400))) != nil, let self, let webView else { return }
                if tab?.failure != nil { return }
                if webView.isLoading { gone = 0; continue }
                var shown: Bool?
                do {
                    shown = try await webView.callAsyncJavaScript(PasswordForms.isShown, in: frame.isMainFrame ? nil : frame, contentWorld: PageWatch.world) as? Bool
                } catch { shown = frame.isMainFrame ? nil : false }     // giriş çerçevesi kaldırılmış
                gone = shown == false ? gone + 1 : 0
                if gone >= 2 {
                    if !Task.isCancelled { offer = wants(a) }
                    return
                }
            }
        }
    }

    /// Sorulacak bir şey yoksa nil.
    private func wants(_ a: Attempt) -> Offer? {
        guard let store, tab?.browser?.settings.values.savesPasswords == true, !store.never.contains(a.site) else { return nil }
        if let f = filled, f.site == a.site, f.password == a.password, a.user.isEmpty || f.user == a.user { return nil }
        if a.user.isEmpty, store.items(for: a.site).contains(where: { store.revealed($0) == a.password }) { return nil }
        let old = store.item(a.site, a.user)
        // Kilit kapalıysa karşılaştırılamaz; o zaman sorulur.
        if let old, store.revealed(old) == a.password { return nil }
        return Offer(site: a.site, user: a.user, password: a.password, isUpdate: old != nil)
    }

    func save(_ o: Offer, user: String) {
        guard let store else { return }
        offer = nil
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try store.set(o.password, site: o.site, user: user)
            filled = Attempt(site: o.site, user: user, password: o.password)
        } catch { tab?.browser?.message = "Şifre kaydedilemedi. \(error.localizedDescription)" }
    }

    func never(_ o: Offer) {
        store?.never.insert(o.site)
        offer = nil
    }

    /// Sayfa bellekten bırakılınca yarım kalan girişler unutulur; sorulmuş soru durur.
    func reset() {
        waiting?.cancel()
        menu = nil
        firstStep = nil
        filled = nil
    }
}
