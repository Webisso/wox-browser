import SwiftUI

@main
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyTheme()
        manager.followPageSettings()
        manager.openInitialWindows()
        Task { await manager.removeLeftoverStores() }
        Task { await manager.askForUpdateAtLaunch() }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
        if !visible { manager.openInitialWindows() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        ProfileManager.confirmStopping(manager.runningDownloads) ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { manager.saveSessions() }

    /// Temayı uygular ve ayar değişince yeniden çağrılır.
    private func applyTheme() {
        withObservationTracking {
            NSApp.appearance = manager.settings.appearance
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyTheme() }
        }
    }
}
