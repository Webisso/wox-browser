import SwiftUI

struct WoxBrowserApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        // Pencereleri ProfileManager yönetir; bu boş sahne yalnızca menü çubuğu için var.
        Settings { EmptyView() }
            .commands { BrowserCommands(manager: appDelegate.manager) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let manager = ProfileManager(root: AppFolder.url)
    private var correctsTyping: Bool?
    /// Bağlantı uygulamayı açtırdıysa pencerelerden önce gelir; nil: pencereler hazır.
    private var waiting: [URL]? = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyTheme()
        applyTyping()
        manager.followPageSettings()
        manager.passwordLock.followScreen()
        manager.openInitialWindows()
        let urls = waiting ?? []
        waiting = nil
        manager.openFromOutside(urls)
        Task { await RouteWatch.follow(RouteWatch.routes()) { await RouteWatch.renew { self.manager.openBrowsers.map(\.browser) } } }
        Task { await manager.removeLeftoverStores() }
        Task { await manager.webApps.updateOutdated() }
        Task { await manager.askForUpdateAtLaunch() }
    }

    /// Başka uygulamalarda tıklanan bağlantılar ve "Birlikte Aç" ile gelen dosyalar.
    func application(_ application: NSApplication, open urls: [URL]) {
        if waiting != nil { waiting! += urls } else { manager.openFromOutside(urls) }
    }

    /// Yüklü uygulamalar Finder'dan silinmiş olabilir.
    func applicationDidBecomeActive(_ notification: Notification) { manager.webApps.reload() }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
        if !visible { manager.openInitialWindows() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !manager.isBackupBusy }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !manager.isBackupBusy else { NSSound.beep(); return .terminateCancel }
        return ProfileManager.confirmDisconnecting(manager.liveTerminals) && ProfileManager.confirmDiscarding(manager.unsavedDatabases) && ProfileManager.confirmStopping(manager.runningDownloads) ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { manager.saveSessions() }

    /// Otomatik düzeltme ayarı; açık sayfalarda da hemen değişir.
    private func applyTyping() {
        let on = withObservationTracking { manager.settings.values.correctsTyping } onChange: { [weak self] in
            Task { @MainActor in self?.applyTyping() }
        }
        // Ayarların başka bir alanı değişince de haber gelir.
        guard on != correctsTyping else { return }
        correctsTyping = on
        TypingAid.apply(on, to: manager.openBrowsers.flatMap { $0.browser.tabs.compactMap(\.webView) })
    }

    /// Temayı uygular ve ayar değişince yeniden çağrılır.
    private func applyTheme() {
        withObservationTracking {
            NSApp.appearance = manager.settings.appearance
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyTheme() }
        }
    }
}
