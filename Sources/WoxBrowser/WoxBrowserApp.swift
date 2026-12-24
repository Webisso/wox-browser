import SwiftUI

@main
struct WoxBrowserApp: App {
    @State private var browser = Browser()

    var body: some Scene {
        Window("WoxBrowser", id: "main") {
            ContentView()
                .environment(browser)
                .frame(minWidth: 520, minHeight: 360)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 800)
        .commands { BrowserCommands(browser: browser) }
    }
}
