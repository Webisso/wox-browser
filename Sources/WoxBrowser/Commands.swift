import SwiftUI

struct BrowserCommands: Commands {
    let manager: ProfileManager

    var body: some Commands {
        let browser = manager.current
        let tab = browser?.active

        CommandGroup(replacing: .appSettings) {
            Button("Ayarlar…") { manager.showSettings() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Yeni Sekme") { browser?.newTab() }.keyboardShortcut("t")
        }
        CommandGroup(replacing: .importExport) {
            Button("Yer İşaretlerini İçe Aktar…") { if let browser { BookmarkImporter.run(into: browser) } }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Sekmeyi Kapat") { closeTab() }.keyboardShortcut("w")
        }
        CommandMenu("Yer İşaretleri") {
            Button("Sayfayı Çubuğa Ekle") { browser?.bookmarkActivePage() }
                .keyboardShortcut("d").disabled(tab?.url == nil)
            Divider()
            Toggle("Yer İşareti Çubuğunu Göster", isOn: Bindable(manager.settings).values.showsBookmarkBar)
                .keyboardShortcut("b", modifiers: [.command, .shift])
            BarStylePicker(settings: manager.settings)
        }
        CommandMenu("Gezinme") {
            Button("Komut Paleti…") { browser?.showsPalette.toggle() }.keyboardShortcut("k")
            Button("Adres Çubuğuna Git") { browser?.focusAddress() }.keyboardShortcut("l")
            Divider()
            Button("Geri") { tab?.goBack() }.keyboardShortcut("[").disabled(tab?.canGoBack != true)
            Button("İleri") { tab?.goForward() }.keyboardShortcut("]").disabled(tab?.canGoForward != true)
            Button("Yenile") { tab?.reload() }.keyboardShortcut("r").disabled(tab?.url == nil)
            Button("Önbelleksiz Yenile") { tab?.reloadIgnoringCache() }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(tab?.url == nil)
            Divider()
            Button("Sayfada Bul…") { browser?.startFind() }.keyboardShortcut("f").disabled(tab?.webView == nil)
            Button("Sonrakini Bul") { browser?.find(forward: true) }
                .keyboardShortcut("g").disabled(browser?.findText.isEmpty != false)
            Button("Öncekini Bul") { browser?.find(forward: false) }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(browser?.findText.isEmpty != false)
            Divider()
            Button("Yakınlaştır") { browser?.zoom(1) }.keyboardShortcut("+").disabled(tab?.url == nil)
            Button("Uzaklaştır") { browser?.zoom(-1) }.keyboardShortcut("-").disabled(tab?.url == nil)
            Button("Gerçek Boyut") { browser?.zoom(0) }.keyboardShortcut("0").disabled(tab?.url == nil)
            Divider()
            Button("Sonraki Sekme") { browser?.selectNeighbor(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Önceki Sekme") { browser?.selectNeighbor(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
        }
        CommandMenu("Geliştirici") {
            Button("Web Denetçisi") { if let w = tab?.webView { Inspector.toggle(for: w) } }
                .keyboardShortcut("i", modifiers: [.command, .option]).disabled(tab?.webView == nil)
        }
        CommandMenu("Profiller") {
            ProfileMenuItems(manager: manager, checked: manager.currentID)
        }
    }

    private func closeTab() {
        if let key = NSApp.keyWindow {
            if key.sheetParent != nil { return }
            // Ayarlar gibi başka bir pencere öndeyse ⌘W onu kapatır.
            if !manager.isBrowserWindow(key) { return key.performClose(nil) }
        }
        guard let browser = manager.current else { return }
        if browser.isOnlyFreshTab { manager.closeCurrentWindow() } else { browser.close(browser.active) }
    }
}
