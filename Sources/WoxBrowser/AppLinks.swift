import AppKit
import CoreGraphics
import Observation
import SwiftUI
import WebKit

/// Sitelerin Mac'teki uygulamaları açan bağlantıları (slack://, zoommtg://, figma://…).
/// Uygulama ancak kullanıcı onaylayınca açılır; istenirse o site için onay hatırlanır.
@Observable
final class AppLinks {
    struct Request {
        let url: URL
        /// Bağlantıyı açmak isteyen site; adres çubuğuna yazıldıysa nil.
        let site: String?
        let app: URL
        /// Onay ancak kimliği doğrulanmış (https ya da bu Mac'teki) sitelerde hatırlanır.
        var canRemember = false

        var appName: String { FileManager.default.displayName(atPath: app.path).replacing(/\.app$/, with: "") }
    }

    enum Answer { case open, always, cancel }

    /// "claude.ai → claude" biçiminde, bir daha sorulmayacak siteler.
    var allowed: Set<String> { didSet { if allowed != oldValue { try? file?.save(allowed) } } }
    @ObservationIgnored private let file: JSONFile<Set<String>>?

    // Testlerde değiştirilir.
    @ObservationIgnored var find: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    @ObservationIgnored var launch: (URL, URL) async throws -> Void = { url, app in
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    @ObservationIgnored var ask: (Request, NSWindow?) async -> Answer = AppLinks.showQuestion
    /// Kullanıcının son tıklaması ya da tuşa basması.
    @ObservationIgnored var lastInput: () -> Date = {
        let events: [CGEventType] = [.leftMouseDown, .keyDown]
        return .now - (events.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0)
    }

    init(file: JSONFile<Set<String>>? = nil) {
        self.file = file
        allowed = file?.load() ?? []
    }

    /// Sayfaların açmaması gerekenler: dosya paylaşımına bağlanan ya da tarayıcıya ait adresler.
    private static let blocked: Set = ["afp", "smb", "cifs", "nfs", "ftp", "disk", "disks", "file", "shell", "vbscript", "view-source", "nntp", "wox"]

    /// WebKit'in kendisinin gösteremediği, başka bir uygulamaya ait adres mi?
    static func isExternal(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return !["about", "blob", "data", "javascript"].contains(scheme) && !WKWebView.handlesURLScheme(scheme)
    }

    static func isBlocked(_ url: URL) -> Bool { blocked.contains(url.scheme?.lowercased() ?? "") }

    static func key(_ site: String, _ url: URL) -> String { "\(site) → \(url.scheme?.lowercased() ?? "")" }

    /// Adres çubuğuna yazılan `slack://…` gibi bağlantı; açacak uygulama yoksa nil (o zaman aranır).
    func typed(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("://"), let url = URL(string: text), Self.isExternal(url), !Self.isBlocked(url), find(url) != nil else { return nil }
        return url
    }

    private static func showQuestion(_ r: Request, _ window: NSWindow?) async -> Answer {
        let a = NSAlert()
        a.icon = NSWorkspace.shared.icon(forFile: r.app.path)
        a.messageText = "“\(r.appName)” açılsın mı?"
        a.informativeText = r.site.map { "\($0) bu uygulamayı açmak istiyor." } ?? "Yazdığın bağlantı bu uygulamada açılacak."
        a.addButton(withTitle: "Aç")
        a.addButton(withTitle: "Vazgeç")
        if r.canRemember, let site = r.site {
            a.showsSuppressionButton = true
            a.suppressionButton?.title = "\(site) için bir daha sorma"
        }
        let answer = if let window { await a.beginSheetModal(for: window) } else { a.runModal() }
        guard answer == .alertFirstButtonReturn else { return .cancel }
        return a.suppressionButton?.state == .on ? .always : .open
    }
}

extension Tab {
    /// Sayfa başka bir uygulamaya ait adrese gitmek istedi.
    /// - isClick: bağlantının kendisine tıklandı. Düğmeler çoğunlukla betikle ya da yönlendirmeyle geçer.
    /// - inForeignFrame: sayfaya gömülü başka bir site (ör. reklam) istiyor.
    func openInApp(_ url: URL, from origin: WKSecurityOrigin?, isClick: Bool, inForeignFrame: Bool = false) {
        guard let browser, !AppLinks.isBlocked(url) else { return }
        let links = browser.appLinks
        let window = webView?.window ?? browser.tabs.lazy.compactMap { $0.webView?.window }.first
        // Yalnızca uygulamayı açmak için açılmış boş sekme geride kalmasın.
        if openedByPage, webView?.backForwardList.currentItem == nil { browser.close(self, remembers: false) }

        // Posta ve telefon bağlantılarına tıklamak, eskisi gibi doğrudan açar.
        if isClick, ["mailto", "tel", "sms", "facetime"].contains(url.scheme?.lowercased()), let app = links.find(url) {
            Task { try? await links.launch(url, app) }
            return
        }
        guard !isAskingForApp else { return }
        if !isClick {
            let input = links.lastInput()
            // Sayfa kendi kendine art arda uygulama açamaz; yeni istek için kullanıcının bir şeye basması gerekir.
            if let last = lastAppRequest, input <= last { return }
            if inForeignFrame, Date.now.timeIntervalSince(input) > 5 { return }
        }
        let host = origin?.host ?? ""
        let site = host.isEmpty ? webView?.url?.host() ?? self.url?.host() ?? "" : host
        guard let app = links.find(url) else {
            // Betikler uygulamanın yüklü olup olmadığını böyle dener; yalnızca açık tıklamada haber veriyoruz.
            if isClick { browser.message = "Bu bağlantıyı açacak uygulama bu Mac'te yüklü değil (\(url.scheme ?? ""):)." }
            return
        }
        let isTrusted = origin?.protocol == "https" || SiteSecurity.isLocal(host)
        let request = AppLinks.Request(url: url, site: site.isEmpty ? "Bu sayfa" : site, app: app, canRemember: isTrusted && !host.isEmpty)
        isAskingForApp = true
        Task {
            defer { isAskingForApp = false; lastAppRequest = .now }
            let key = AppLinks.key(host, url)
            var answer = request.canRemember && links.allowed.contains(key) ? AppLinks.Answer.open : nil
            if answer == nil {
                if browser.tabs.contains(where: { $0 === self }) { browser.select(self) }
                answer = await links.ask(request, window)
            }
            guard answer != .cancel else { return }
            if answer == .always { links.allowed.insert(key) }
            do { try await links.launch(url, app) } catch { browser.message = "“\(request.appName)” açılamadı: \(error.localizedDescription)" }
        }
    }
}

/// Ayarlar › Uygulamalar'daki izin listesi.
struct AppLinkSettings: View {
    @Bindable var links: AppLinks

    var body: some View {
        Section {
            if links.allowed.isEmpty { Text("Sormadan uygulama açabilen site yok").foregroundStyle(.secondary) }
            SiteExceptions(title: "sormadan açar", sites: $links.allowed)
        } header: { Text("Sitelerin açabildiği uygulamalar") } footer: {
            Text("Bir site Mac'indeki bir uygulamayı açmak isteyince WoxBrowser sorar. “Bir daha sorma” dediklerin burada görünür.")
        }
    }
}
