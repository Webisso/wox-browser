import SwiftUI

struct ContentView: View {
    let profileID: Profile.ID
    /// Pencerenin (Pencere menüsünde görünen) adını günceller.
    var onTitle: (String) -> Void = { _ in }
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let color = manager.profile(profileID)?.color
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                TabStrip()
                Toolbar(profileID: profileID)
                if browser.settings.values.showsBookmarkBar, !browser.isTemporary { BookmarkBar() }
                if let stripe = browser.environment.color { stripe.frame(height: 3) } else { Divider() }
            }
            .background(color ?? Color(nsColor: .windowBackgroundColor))
            // Yazılar profil renginin üzerinde her zaman okunsun.
            .environment(\.colorScheme, color.map { $0.needsLightText ? .dark : .light } ?? systemScheme)
            page
        }
        .overlay { if browser.showsPalette { CommandPalette() } }
        .ignoresSafeArea(edges: .top)
        .onChange(of: browser.active.displayTitle, initial: true) { _, title in onTitle(title) }
        .alert(browser.message ?? "", isPresented: Binding(
            get: { browser.message != nil },
            set: { if !$0 { browser.message = nil } }
        )) { Button("Tamam") {} }
    }

    private var page: some View {
        let tab = browser.active
        return ZStack {
            if tab.devices.isEmpty || tab.page == nil {
                WebContainer(page: tab.page)
            } else {
                DeviceStage(tab: tab)
            }
            if let failure = tab.failure {
                ContentUnavailableView {
                    Label("Sayfa açılamadı", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure.message)
                } actions: {
                    Button("Yeniden Dene") { tab.reload() }
                }
                .background(Color(nsColor: .windowBackgroundColor))
            } else if let page = tab.internalPage {
                InternalPageView(page: page)
            } else if tab.url == nil, tab.webView == nil {
                if browser.settings.values.newTab == .blank {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    StartPage(profile: manager.profile(profileID))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if browser.isFinding { FindBar(browser: browser) }
        }
        .overlay(alignment: .bottomTrailing) {
            if let result = browser.toolResult { ToolResultView(browser: browser, result: result) }
        }
    }
}
