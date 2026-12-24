import SwiftUI

struct ContentView: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var browser = browser
        VStack(spacing: 0) {
            TabStrip()
            Toolbar()
            BookmarkBar()
            Divider()
            page
        }
        .ignoresSafeArea(edges: .top)
        .navigationTitle(browser.active.displayTitle)
        .alert(browser.message ?? "", isPresented: Binding(
            get: { browser.message != nil },
            set: { if !$0 { browser.message = nil } }
        )) { Button("Tamam") {} }
    }

    private var page: some View {
        let tab = browser.active
        return ZStack {
            WebContainer(webView: tab.webView)
            if let failure = tab.failure {
                ContentUnavailableView {
                    Label("Sayfa açılamadı", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure.message)
                } actions: {
                    Button("Yeniden Dene") { tab.reload() }
                }
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
