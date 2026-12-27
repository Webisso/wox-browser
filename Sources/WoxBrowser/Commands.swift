import SwiftUI

struct BrowserCommands: Commands {
    let manager: ProfileManager

    var body: some Commands {
        let browser = manager.current
        let tab = browser?.active

        // Xcode 26 yan yana en fazla on bloğa izin veriyor.
        Group {
            CommandGroup(replacing: .appInfo) {
                Button("WoxBrowser Hakkında") { manager.showAbout() }
                Button("Güncellemeleri Denetle…") { manager.checkForUpdates() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Ayarlar…") { manager.showSettings() }.keyboardShortcut(",")
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("Yeni Sekme") { browser?.newTab() }.keyboardShortcut("n")
            Button("Yeni Geçici Pencere") { manager.openTemporaryWindow() }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .importExport) {
            Button("Yer İşaretlerini İçe Aktar…") { if let browser { BookmarkImporter.run(into: browser) } }
                .disabled(browser?.isTemporary == true)
            Button("Yer İşaretlerini Dışa Aktar…") { if let browser { BookmarkImporter.export(from: browser) } }
                .disabled(browser?.isTemporary != false || browser?.bookmarks.items.isEmpty == true)
            Button("Şifreleri İçe Aktar…") { if let browser { PasswordImporter.run(into: browser) } }
                .disabled(browser?.isTemporary != false)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Sekmeyi Kapat") { closeTab() }.keyboardShortcut("w")
        }
        CommandMenu("Yer İşaretleri") {
            Button("Sayfayı Ekle…") { if let browser { BookmarkEditor.addPage(of: browser) } }
                .keyboardShortcut("d").disabled(tab?.url == nil || browser?.isTemporary == true)
            Button("Yer İşareti Yöneticisi") { browser?.show(.bookmarks) }
                .keyboardShortcut("b", modifiers: [.command, .option]).disabled(browser == nil || browser?.isTemporary == true)
            Button("Yeni Klasör…") { if let browser { BookmarkEditor.newFolder(in: browser.bookmarks) } }
                .disabled(browser == nil || browser?.isTemporary == true)
            Divider()
            Button(browser?.showsBookmarkBar == true ? "Çubuğu Burada Gizle" : "Çubuğu Burada Göster") { browser?.toggleBookmarkBar() }
                .keyboardShortcut("b", modifiers: [.command, .shift]).disabled(browser == nil || browser?.isTemporary == true)
            BarPlaceMenu(settings: manager.settings)
            BarStylePicker(settings: manager.settings)
        }
        CommandMenu("Gezinme") {
            Button("Komut Paleti…") { browser?.showsPalette.toggle() }.keyboardShortcut("k")
            Button("Adres Çubuğuna Git") { browser?.focusAddress() }.keyboardShortcut("l")
            Divider()
            Button("Geri") { tab?.goBack() }.keyboardShortcut("[").disabled(tab?.canGoBack != true)
            Button("İleri") { tab?.goForward() }.keyboardShortcut("]").disabled(tab?.canGoForward != true)
            Button("Yenile") { tab?.reload() }.keyboardShortcut("r").disabled(tab?.url == nil)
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
            TabGroupMenuItems(browser: browser, hasShortcuts: true)
            Divider()
            Button("Sonraki Sekme") { browser?.selectNeighbor(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Önceki Sekme") { browser?.selectNeighbor(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
            Menu("Sekmeye Git") {
                ForEach(1..<10) { n in
                    Button(n == 9 ? "Son Sekme" : "\(n). Sekme") { browser?.selectTab(number: n) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")))
                }
            }
        }
        CommandMenu("Geçmiş") {
            Button("Geçmişi Göster") { browser?.show(.history) }.keyboardShortcut("y").disabled(browser == nil)
            Button("İndirilenler") { browser?.show(.downloads) }
                .keyboardShortcut("l", modifiers: [.command, .option]).disabled(browser == nil)
            Button("Şifreler") { browser?.show(.passwords) }.disabled(browser == nil || browser?.isTemporary == true)
            Divider()
            Button("Çerezler") { manager.showLibrary(.cookies) }.disabled(browser == nil)
            Button("Yerel Depo") { manager.showLibrary(.storage) }.disabled(browser == nil)
        }
        CommandMenu("Araçlar") {
            Button(browser?.showsChat == true ? "Claude Panelini Kapat" : "Claude ile Sohbet") { browser?.showsChat.toggle() }
                .keyboardShortcut("a", modifiers: [.command, .option]).disabled(browser == nil)
            Button("Yeni Claude Sohbeti Sekmesi") { if let browser { browser.showChat(browser.chats.new().id) } }.disabled(browser == nil)
            Divider()
            PageToolsMenuItems(browser: browser, manager: manager, hasShortcuts: true)
        }
        CommandMenu("Geliştirici") {
            DeveloperMenuItems(browser: browser, hasShortcuts: true)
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
        if browser.isOnlyFreshTab { manager.closeCurrentWindow() } else { browser.closeAsking(browser.active) }
    }
}
