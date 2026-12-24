import SwiftUI

struct ContentView: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        WebContainer(webView: browser.tab.webView)
    }
}
