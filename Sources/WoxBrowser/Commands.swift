import SwiftUI

struct BrowserCommands: Commands {
    let manager: ProfileManager

    var body: some Commands {
        let browser = manager.current
        let tab = browser?.active

        // Xcode 26 yan yana en fazla on bloğa izin veriyor.
        Group {
            IconCommandGroup(replacing: .appInfo) {
                Button("WoxBrowser Hakkında", systemImage: "info.circle") { manager.showAbout() }
                Button("Güncellemeleri Denetle…", systemImage: "arrow.triangle.2.circlepath") { manager.checkForUpdates() }
            }
            IconCommandGroup(replacing: .appSettings) {
                Button("Ayarlar…", systemImage: "gearshape") { manager.showSettings() }.keyboardShortcut(",")
            }
        }
        IconCommandGroup(replacing: .newItem) {
            Button("Yeni Sekme", systemImage: "plus") { manager.front?.newTab() }.keyboardShortcut("n")
            Button(browser?.closed.last?.window == nil ? "Kapanan Sekmeyi Yeniden Aç" : "Kapanan Pencereyi Yeniden Aç", systemImage: "arrow.uturn.backward") { manager.reopenClosed() }
                .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(browser?.closed.isEmpty != false)
            Button("Yeni Geçici Pencere", systemImage: "eyeglasses") { manager.openTemporaryWindow() }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
        IconCommandGroup(replacing: .importExport) {
            Button("Yer İşaretlerini İçe Aktar…", systemImage: "square.and.arrow.down") { if let browser = manager.front { BookmarkImporter.run(into: browser) } }
                .disabled(browser?.isTemporary == true)
            Button("Yer İşaretlerini Dışa Aktar…", systemImage: "square.and.arrow.up") { if let browser = manager.front { BookmarkImporter.export(from: browser) } }
                .disabled(browser?.isTemporary != false || browser?.bookmarks.items.isEmpty == true)
            Button("Şifreleri İçe Aktar…", systemImage: "key") { if let browser = manager.front { PasswordImporter.run(into: browser) } }
                .disabled(browser?.isTemporary != false)
        }
        IconCommandGroup(replacing: .saveItem) {
            Button("Sekmeyi Kapat", systemImage: "xmark") { closeTab() }.keyboardShortcut("w")
        }
        IconCommandMenu("Yer İşaretleri") {
            Button("Sayfayı Ekle…", systemImage: "star") { if let browser = manager.front { BookmarkEditor.addPage(of: browser) } }
                .keyboardShortcut("d").disabled(tab?.url == nil || browser?.isTemporary == true)
            Button("Yer İşareti Yöneticisi", systemImage: "list.bullet") { manager.front?.show(.bookmarks) }
                .keyboardShortcut("b", modifiers: [.command, .option]).disabled(browser == nil || browser?.isTemporary == true)
            Button("Yeni Klasör…", systemImage: "folder.badge.plus") { if let browser = manager.front { BookmarkEditor.newFolder(in: browser.bookmarks) } }
                .disabled(browser == nil || browser?.isTemporary == true)
            Divider()
            Button(browser?.showsBookmarkBar == true ? "Çubuğu Burada Gizle" : "Çubuğu Burada Göster", systemImage: (browser?.showsBookmarkBar == true ? "eye.slash" : "eye")) { manager.front?.toggleBookmarkBar() }
                .keyboardShortcut("b", modifiers: [.command, .shift]).disabled(browser == nil || browser?.isTemporary == true)
            BarPlaceMenu(settings: manager.settings)
            BarStylePicker(settings: manager.settings)
        }
        IconCommandMenu("Gezinme") {
            Button("Komut Paleti…", systemImage: "command") { manager.front?.showsPalette.toggle() }.keyboardShortcut("k")
            Button("Adres Çubuğuna Git", systemImage: "character.cursor.ibeam") { manager.front?.focusAddress() }.keyboardShortcut("l")
            Divider()
            Button("Geri", systemImage: "chevron.left") { manager.front?.active.goBack() }.keyboardShortcut("[").disabled(tab?.canGoBack != true)
            Button("İleri", systemImage: "chevron.right") { manager.front?.active.goForward() }.keyboardShortcut("]").disabled(tab?.canGoForward != true)
            Button("Yenile", systemImage: "arrow.clockwise") { manager.front?.active.reload() }.keyboardShortcut("r").disabled(tab?.url == nil)
            Divider()
            Button("Sayfada Bul…", systemImage: "text.magnifyingglass") { manager.front?.startFind() }.keyboardShortcut("f").disabled(tab?.webView == nil)
            Button("Sonrakini Bul", systemImage: "chevron.down") { manager.front?.find(forward: true) }
                .keyboardShortcut("g").disabled(browser?.findText.isEmpty != false)
            Button("Öncekini Bul", systemImage: "chevron.up") { manager.front?.find(forward: false) }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(browser?.findText.isEmpty != false)
            Divider()
            Button("Yakınlaştır", systemImage: "plus.magnifyingglass") { manager.front?.zoom(1) }.keyboardShortcut("+").disabled(tab?.url == nil)
            Button("Uzaklaştır", systemImage: "minus.magnifyingglass") { manager.front?.zoom(-1) }.keyboardShortcut("-").disabled(tab?.url == nil)
            Button("Gerçek Boyut", systemImage: "1.magnifyingglass") { manager.front?.zoom(0) }.keyboardShortcut("0").disabled(tab?.url == nil)
            Divider()
            TabGroupMenuItems(browser: browser, front: { manager.front })
            Divider()
            Button("Sonraki Sekme", systemImage: "arrow.right.square") { manager.front?.selectNeighbor(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Önceki Sekme", systemImage: "arrow.left.square") { manager.front?.selectNeighbor(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
            IconMenu("Sekmeye Git", systemImage: "rectangle.stack") {
                ForEach(1..<10) { n in
                    Button(n == 9 ? "Son Sekme" : "\(n). Sekme", systemImage: (n == 9 ? "arrow.right.to.line" : "\(n).square")) { manager.front?.selectTab(number: n) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")))
                }
            }
        }
        IconCommandMenu("Geçmiş") {
            Button("Geçmişi Göster", systemImage: "clock") { manager.front?.show(.history) }.keyboardShortcut("y").disabled(browser == nil)
            Button("İndirilenler", systemImage: "arrow.down.circle") { manager.front?.show(.downloads) }
                .keyboardShortcut("l", modifiers: [.command, .option]).disabled(browser == nil)
            Button("Şifreler", systemImage: "key") { manager.front?.show(.passwords) }.disabled(browser == nil || browser?.isTemporary == true)
            Divider()
            Button("Çerezler", systemImage: "circle.grid.2x2") { manager.showLibrary(.cookies) }.disabled(browser == nil)
            Button("Yerel Depo", systemImage: "externaldrive") { manager.showLibrary(.storage) }.disabled(browser == nil)
        }
        IconCommandMenu("Araçlar") {
            Button(browser?.showsChat == true ? "Claude Panelini Kapat" : "Claude ile Sohbet", systemImage: "sparkles") { manager.front?.showsChat.toggle() }
                .keyboardShortcut("a", modifiers: [.command, .option]).disabled(browser == nil)
            Button("Yeni Claude Sohbeti Sekmesi", systemImage: "plus.bubble") { if let browser = manager.front { browser.showChat(browser.chats.new().id) } }.disabled(browser == nil)
            Button(browser?.showsImages == true ? "Görsel Panelini Kapat" : "Görsel Üret ve Düzenle", systemImage: "photo") { manager.front?.showsImages.toggle() }
                .keyboardShortcut("a", modifiers: [.command, .shift]).disabled(browser == nil)
            Button(browser?.showsSpeed == true ? "Hız Testini Kapat" : "İnternet Hız Testi", systemImage: "speedometer") { manager.front?.showsSpeed.toggle() }.disabled(browser == nil)
            Divider()
            IconMenu("Uygulamalar", systemImage: "square.grid.2x2") { WebAppMenuItems(browser: browser, manager: manager, front: { manager.front }) }
            Divider()
            PageToolsMenuItems(browser: browser, manager: manager, front: { manager.front })
        }
        IconCommandMenu("Geliştirici") {
            DeveloperMenuItems(browser: browser, front: { manager.front })
        }
        IconCommandMenu("Profiller") {
            ProfileMenuItems(manager: manager, checked: manager.currentID)
        }
    }

    private func closeTab() {
        if let key = NSApp.keyWindow {
            if key.sheetParent != nil { return }
            // Ayarlar gibi başka bir pencere öndeyse ⌘W onu kapatır.
            if !manager.isBrowserWindow(key) { return key.performClose(nil) }
        }
        guard let browser = manager.front else { return }
        if browser.isOnlyFreshTab { manager.closeCurrentWindow() } else { browser.closeAsking(browser.active) }
    }
}
