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
            Button("Adres Çubuğuna Git") { browser?.focusAddress() }.keyboardShortcut("l")
            Divider()
            Button("Geri") { tab?.goBack() }.keyboardShortcut("[").disabled(tab?.canGoBack != true)
            Button("İleri") { tab?.goForward() }.keyboardShortcut("]").disabled(tab?.canGoForward != true)
            Button("Yenile") { tab?.reload() }.keyboardShortcut("r").disabled(tab?.url == nil)
            Divider()
            Button("Sonraki Sekme") { browser?.selectNeighbor(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Önceki Sekme") { browser?.selectNeighbor(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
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
