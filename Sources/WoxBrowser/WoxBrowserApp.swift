import SwiftUI

@main
struct WoxBrowserApp: App {
    @State private var browser = Browser(
        sessionFile: JSONFile(url: AppFolder.url.appending(path: "oturum.json")),
        bookmarks: BookmarkStore(file: JSONFile(url: AppFolder.url.appending(path: "yer-isaretleri.json")))
    )
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        Window("WoxBrowser", id: "main") {
            ContentView()
                .environment(browser)
                .onAppear {
                    appDelegate.browser = browser
                    browser.startSleepTimer()
                }
                .frame(minWidth: 520, minHeight: 360)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 800)
        .commands { BrowserCommands(browser: browser) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var browser: Browser?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { browser?.saveSession() }
}
