import SwiftUI
import WebKit

/// Sayfada arama (⌘F). Return sonraki, ⇧Return önceki, Esc kapatır.
struct FindBar: View {
    @Bindable var browser: Browser
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Sayfada bul", text: $browser.findText)
                .textFieldStyle(.plain)
                .frame(width: 200)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    browser.find(forward: !press.modifiers.contains(.shift))
                    return .handled
                }
                .onExitCommand { browser.endFind() }
            if browser.findFailed { Text("Bulunamadı").font(.system(size: 11)).foregroundStyle(.red) }
            IconButton("chevron.up", "Önceki", enabled: !browser.findText.isEmpty) { browser.find(forward: false) }
            IconButton("chevron.down", "Sonraki", enabled: !browser.findText.isEmpty) { browser.find(forward: true) }
            IconButton("xmark", "Kapat") { browser.endFind() }
        }
        .font(.system(size: 13))
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 38)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary) }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .padding(10)
        .onAppear { focused = true }
        .onChange(of: browser.findFocusRequest) { focused = true }
        .onChange(of: browser.findText) { browser.find(forward: true, restart: true) }
    }
}
