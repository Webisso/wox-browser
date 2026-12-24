import AppKit
import SwiftUI
import WebKit

/// Hem menü çubuğundaki Araçlar menüsü hem araç çubuğundaki düğme bunu gösterir.
struct PageToolsMenuItems: View {
    let browser: Browser?
    let manager: ProfileManager
    /// Kısayollar yalnızca menü çubuğundaki kopyada tanımlanır.
    var hasShortcuts = false

    var body: some View {
        let url = browser?.active.url
        @Bindable var settings = manager.settings
        Toggle("Reklam ve İzleyicileri Engelle", isOn: Binding(
            get: { settings.values.blocksAds },
            set: { on in change { $0.blocksAds = on } }))
        if settings.values.blocksAds, let site = ContentBlocker.key(url) {
            let allowed = ContentBlocker.isAllowed(url, in: settings.values.adsAllowed)
            Button(allowed ? "\(site): Engellemeyi Aç" : "\(site): Engellemeyi Kapat") {
                change { p in
                    if allowed {
                        p.adsAllowed = p.adsAllowed.filter { site != $0 && !site.hasSuffix("." + $0) }
                    } else {
                        p.adsAllowed.insert(site)
                    }
                }
            }
        }
        Divider()
        Toggle("Sayfaları Karart", isOn: $settings.values.darkPages)
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("d", modifiers: [.command, .option]) : nil)
        if settings.values.darkPages, let site = SiteEnvironment.key(url) {
            let isException = settings.values.darkExceptions.contains(site)
            Button(isException ? "\(site): Karart" : "\(site): Karartma") {
                if isException { settings.values.darkExceptions.remove(site) } else { settings.values.darkExceptions.insert(site) }
            }
        }
    }

    /// Engelleme kuralları ancak yeniden yüklenen sayfada görünür.
    private func change(_ edit: (inout Preferences) -> Void) {
        edit(&manager.settings.values)
        Task {
            await manager.blocker.refresh()
            if browser?.active.isSleeping == false { browser?.active.reload() }
        }
    }
}

/// Ayarlardaki "şu sitelerde kapalı" listesi.
struct SiteExceptions: View {
    let title: String
    @Binding var sites: Set<String>

    var body: some View {
        ForEach(sites.sorted(), id: \.self) { site in
            HStack {
                Text(site)
                Spacer()
                Text(title).foregroundStyle(.secondary)
                Button { sites.remove(site) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("\(site) sitesini listeden çıkar")
            }
        }
    }
}
