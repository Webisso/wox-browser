import SwiftUI

struct BrowserCommands: Commands {
    let browser: Browser

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Yeni Sekme") { browser.newTab() }.keyboardShortcut("t")
        }
        CommandGroup(replacing: .importExport) {
            Button("Yer İşaretlerini İçe Aktar…") { BookmarkImporter.run(into: browser) }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Sekmeyi Kapat") { closeTab() }.keyboardShortcut("w")
        }
        CommandMenu("Yer İşaretleri") {
            Button("Sayfayı Çubuğa Ekle") { browser.bookmarkActivePage() }
                .keyboardShortcut("d").disabled(browser.active.url == nil)
        }
        CommandMenu("Gezinme") {
            Button("Adres Çubuğuna Git") { browser.focusAddress() }.keyboardShortcut("l")
            Divider()
            Button("Geri") { browser.active.goBack() }
                .keyboardShortcut("[").disabled(!browser.active.canGoBack)
            Button("İleri") { browser.active.goForward() }
                .keyboardShortcut("]").disabled(!browser.active.canGoForward)
            Button("Yenile") { browser.active.reload() }
                .keyboardShortcut("r").disabled(browser.active.url == nil)
            Divider()
            Button("Sonraki Sekme") { browser.selectNeighbor(1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Önceki Sekme") { browser.selectNeighbor(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
        }
    }

    private func closeTab() {
        // Önde başka bir pencere varsa (ör. Hakkında) ⌘W onu kapatsın.
        if let key = NSApp.keyWindow, key.identifier?.rawValue.hasPrefix("main") != true, key.sheetParent == nil {
            key.performClose(nil)
        } else if browser.tabs.count == 1, browser.active.url == nil {
            NSApp.keyWindow?.performClose(nil)
        } else {
            browser.close(browser.active)
        }
    }
}
