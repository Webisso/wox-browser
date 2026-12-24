import SwiftUI

struct BrowserCommands: Commands {
    let browser: Browser

    var body: some Commands {
        CommandMenu("Gezinme") {
            Button("Adres Çubuğuna Git") { browser.focusAddress() }.keyboardShortcut("l")
            Divider()
            Button("Geri") { browser.active.goBack() }
                .keyboardShortcut("[").disabled(!browser.active.canGoBack)
            Button("İleri") { browser.active.goForward() }
                .keyboardShortcut("]").disabled(!browser.active.canGoForward)
            Button("Yenile") { browser.active.reload() }
                .keyboardShortcut("r").disabled(browser.active.url == nil)
        }
    }
}
