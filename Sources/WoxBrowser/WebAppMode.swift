import AppKit
import SwiftUI
import WebKit

@main
enum Launcher {
    /// Yüklenmiş siteler de bu programı çalıştırır; Info.plist'lerinde hangi site oldukları yazar.
    static func main() { if WebAppInfo.current == nil { WoxBrowserApp.main() } else { WebAppMain.main() } }
}

struct WebAppMain: App {
    @NSApplicationDelegateAdaptor private var delegate: WebAppDelegate

    var body: some Scene {
        Settings { EmptyView() }.commands { WebAppCommands(delegate: delegate) }
    }
}

/// Tek siteyi kendi penceresinde açan uygulama. Profil, yer işareti ve tarayıcının öbür parçaları yoktur.
@Observable
final class WebAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    @ObservationIgnored let info = WebAppInfo.current!
    private(set) var browser: Browser?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var blocker: ContentBlocker?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tema, engelleme gibi tercihler tarayıcıdan okunur, oraya yazılmaz.
        let folder = URL(filePath: info.folder)
        let settings = AppSettings()
        if let data = try? Data(contentsOf: folder.appending(path: "../../ayarlar.json").standardizedFileURL),
           let saved = try? JSONDecoder().decode(Preferences.self, from: data) { settings.values = saved }
        settings.values.sleepEnabled = false
        NSApp.appearance = settings.appearance
        TypingAid.apply(settings.values.correctsTyping)
        Task { await RouteWatch.follow(RouteWatch.routes()) { await RouteWatch.renew { [self.browser].compactMap(\.self) } } }
        Task {
            let store = WKWebsiteDataStore.default()
            await Self.importCookies(folder.appending(path: "cerezler"), to: store)
            let configuration = WebEngine.makeConfiguration(store: store)
            let blocker = ContentBlocker(settings: settings)
            blocker.attach(configuration.userContentController)
            await blocker.refresh()
            self.blocker = blocker
            let b = Self.makeBrowser(info, settings: settings, folder: folder, configuration: configuration)
            browser = b
            show(b)
        }
    }

    static func makeBrowser(_ info: WebAppInfo, settings: AppSettings, folder: URL?, configuration: WKWebViewConfiguration) -> Browser {
        Browser(settings: settings, downloads: DownloadStore(settings: settings),
                zooms: ZoomStore(file: folder.map { JSONFile(url: $0.appending(path: "yakinlastirma.json")) }),
                appLinks: AppLinks(file: folder.map { JSONFile(url: $0.appending(path: "uygulama-izinleri.json")) }),
                permissions: SitePermissions(file: folder.map { JSONFile(url: $0.appending(path: "site-izinleri.json")) }),
                webApp: info, configuration: configuration, adopting: Tab(url: info.start, title: info.name))
    }

    /// Yüklenirken tarayıcıdan verilen oturum; bir kez okunur ve silinir.
    static func importCookies(_ file: URL, to store: WKWebsiteDataStore) async {
        guard let data = try? Data(contentsOf: file) else { return }
        for c in (try? CookieBackup.read(data)) ?? [] { await store.httpCookieStore.setCookie(c) }
        try? FileManager.default.removeItem(at: file)
    }

    private func show(_ browser: Browser) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.tabbingMode = .disallowed
        w.isRestorable = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.contentMinSize = NSSize(width: 360, height: 300)
        w.delegate = self
        w.title = info.name
        let host = NSHostingView(rootView: WebAppView(info: info, browser: browser).environment(browser))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        w.setFrameAutosaveName("pencere")
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        ProfileManager.confirmStopping(browser?.downloads.running.count ?? 0) ? .terminateNow : .terminateCancel
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Soruyu uygulama kapanırken bir kez soruyoruz.
        if browser?.downloads.running.isEmpty == false { NSApp.terminate(nil); return false }
        return true
    }

    /// Önce açılmış alt pencereyi, yoksa uygulamayı kapatır.
    func close() {
        if NSApp.keyWindow?.sheetParent != nil { return }
        guard NSApp.keyWindow === window, let browser, browser.tabs.count > 1 else { NSApp.keyWindow?.performClose(nil); return }
        browser.close(browser.active, remembers: false)
    }
}

extension WebAppInfo {
    /// Sitenin dışındaki bağlantı, siteyi yükleyen tarayıcıda açılır.
    func openInBrowser(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browserID) else { NSWorkspace.shared.open(url); return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct WebAppView: View {
    let info: WebAppInfo
    let browser: Browser

    var body: some View {
        let tab = browser.active, color = info.colorHex.flatMap(Color.init(hex:))
        // Giriş sayfası gibi başka siteye geçildiyse nerede olunduğu görünür.
        let away = tab.url.flatMap { info.contains($0) || !["http", "https"].contains($0.scheme) ? nil : $0.host(percentEncoded: false) }
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 5) {
                    if away != nil { Image(systemName: tab.security == .secure ? "lock.fill" : "exclamationmark.triangle.fill").font(.system(size: 10)) }
                    Text(away ?? (tab.title.isEmpty ? info.name : tab.title)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 160)
                HStack(spacing: 2) {
                    if browser.tabs.count > 1 {
                        IconButton("xmark", "Bu pencereyi kapat ve \(info.name) uygulamasına dön") { browser.close(tab, remembers: false) }
                    }
                    IconButton("chevron.left", "Geri", enabled: tab.canGoBack) { tab.goBack() }
                    IconButton("chevron.right", "İleri", enabled: tab.canGoForward) { tab.goForward() }
                    Spacer()
                    if tab.isLoading { ProgressView().controlSize(.small).padding(.trailing, 6) }
                    SitePermissionButton(browser: browser)
                    IconButton("arrow.clockwise", "Yenile") { tab.reload() }
                    IconButton("safari", "WoxBrowser'da aç", enabled: tab.url != nil) { if let url = tab.url { info.openInBrowser(url) } }
                }
                .padding(.leading, 78).padding(.trailing, 8)
            }
            .frame(height: 34)
            .background(color ?? Color(nsColor: .windowBackgroundColor))
            .modifier(TextScheme(color: color))
            Divider()
            ZStack {
                WebContainer(page: tab.page)
                if let failure = tab.failure { ErrorPage(tab: tab, failure: failure, browser: browser) }
                if let file = tab.previewFile { FilePreview(url: file).id(file) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                VStack(alignment: .trailing, spacing: 0) {
                    if browser.isFinding { FindBar(browser: browser) }
                    DownloadNotices(browser: browser)
                }
            }
            .overlay(alignment: .topLeading) { PermissionPromptView(browser: browser) }
        }
        .ignoresSafeArea(edges: .top)
        .alert(browser.message ?? "", isPresented: Binding(get: { browser.message != nil }, set: { if !$0 { browser.message = nil } })) { Button("Tamam") {} }
    }

    /// Yazılar sitenin renginin üzerinde okunsun.
    private struct TextScheme: ViewModifier {
        let color: Color?
        @Environment(\.colorScheme) private var system
        func body(content: Content) -> some View { content.environment(\.colorScheme, color.map { $0.needsLightText ? .dark : .light } ?? system) }
    }
}

struct WebAppCommands: Commands {
    let delegate: WebAppDelegate

    var body: some Commands {
        let browser = delegate.browser, tab = browser?.active
        IconCommandGroup(replacing: .appSettings) {}
        IconCommandGroup(replacing: .newItem) {
            Button("Ana Sayfa", systemImage: "house") { browser?.active.load(delegate.info.start) }.keyboardShortcut("h", modifiers: [.command, .shift]).disabled(browser == nil)
            Button("WoxBrowser'da Aç", systemImage: "safari") { if let url = browser?.active.url { delegate.info.openInBrowser(url) } }
                .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(tab?.url == nil)
            Button("Bağlantıyı Kopyala", systemImage: "link") { if let url = browser?.active.url { Browser.copy(url.absoluteString) } }.disabled(tab?.url == nil)
        }
        IconCommandGroup(replacing: .saveItem) { Button("Kapat", systemImage: "xmark") { delegate.close() }.keyboardShortcut("w") }
        IconCommandMenu("Gezinme") {
            Button("Geri", systemImage: "chevron.left") { browser?.active.goBack() }.keyboardShortcut("[").disabled(tab?.canGoBack != true)
            Button("İleri", systemImage: "chevron.right") { browser?.active.goForward() }.keyboardShortcut("]").disabled(tab?.canGoForward != true)
            Button("Yenile", systemImage: "arrow.clockwise") { browser?.active.reload() }.keyboardShortcut("r").disabled(browser == nil)
            Button("Önbelleksiz Yenile", systemImage: "arrow.clockwise.circle") { browser?.active.reloadIgnoringCache() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(browser == nil)
            Divider()
            Button("Sayfada Bul…", systemImage: "text.magnifyingglass") { browser?.startFind() }.keyboardShortcut("f").disabled(tab?.webView == nil)
            Divider()
            Button("Yakınlaştır", systemImage: "plus.magnifyingglass") { browser?.zoom(1) }.keyboardShortcut("+").disabled(browser == nil)
            Button("Uzaklaştır", systemImage: "minus.magnifyingglass") { browser?.zoom(-1) }.keyboardShortcut("-").disabled(browser == nil)
            Button("Gerçek Boyut", systemImage: "1.magnifyingglass") { browser?.zoom(0) }.keyboardShortcut("0").disabled(browser == nil)
        }
    }
}
