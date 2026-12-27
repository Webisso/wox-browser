import AppKit
import SwiftUI

/// Mac'in varsayılan tarayıcısı olma. macOS yalnızca Info.plist'te http ve https bildiren uygulamaları seçtirir.
enum DefaultBrowser {
    private static let sample = URL(string: "https://example.com")!

    static var isCurrent: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: sample), let id = Bundle.main.bundleIdentifier else { return false }
        return Bundle(url: app)?.bundleIdentifier == id
    }

    /// macOS kullanıcıya kendi penceresiyle sorar; https onunla birlikte değişir.
    static func request() async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
    }
}

/// Ayarlar › Genel'deki satır.
struct DefaultBrowserRow: View {
    @State private var isCurrent = DefaultBrowser.isCurrent
    @State private var isAsking = false

    var body: some View {
        LabeledContent("Varsayılan tarayıcı") {
            if isCurrent { Label("WoxBrowser", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else {
                Button("Varsayılan Yap…") {
                    isAsking = true
                    Task {
                        // Vazgeçmek de hata sayılır; sonucu sistemden okuyoruz.
                        try? await DefaultBrowser.request()
                        isCurrent = DefaultBrowser.isCurrent
                        isAsking = false
                    }
                }
                .disabled(isAsking)
            }
        }
        // Sistem Ayarları'ndan da değiştirilebilir.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isCurrent = DefaultBrowser.isCurrent }
    }
}
