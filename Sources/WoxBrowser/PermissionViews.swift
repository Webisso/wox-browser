import SwiftUI
import WebKit

/// Adres çubuğunun altında, solda çıkan izin sorusu.
struct PermissionPromptView: View {
    let browser: Browser

    var body: some View {
        let access = browser.active.access
        ZStack(alignment: .topLeading) {
            if let prompt = access.prompt {
                PermissionCard(prompt: prompt, isTemporary: browser.isTemporary) { access.answer(prompt, $0) }.id(prompt.id).padding(10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: access.prompt?.id)
    }
}

private struct PermissionCard: View {
    let prompt: SiteAccess.Prompt
    let isTemporary: Bool
    let answer: (SitePermissions.Decision?) -> Void

    private var note: String {
        if !prompt.origin.canRemember { return "Kararın bu sayfa açık kaldıkça geçerli olur." }
        return isTemporary ? "Kararın geçici pencere kapanınca unutulur." : "Kararın bu site için hatırlanır; adres çubuğundaki simgeden değiştirebilirsin."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: prompt.kinds.first?.symbol ?? "hand.raised.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tint)
                    .frame(width: 30, height: 30).background(.tint.opacity(0.15), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(prompt.origin.name) \(SitePermission.wish(prompt.kinds)) istiyor").font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                IconButton("xmark", "Şimdi değil") { answer(nil) }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Engelle") { answer(.block) }
                Button("İzin Ver") { answer(.allow) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 360)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
        .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("İzin sorusu")
    }
}

/// Bir sitenin izinleri: sor, izin ver ya da engelle. Site bilgisi penceresinde ve yüklü sitelerin penceresinde.
struct SitePermissionRows: View {
    let browser: Browser
    let site: String

    var body: some View {
        let store = browser.permissions
        VStack(alignment: .leading, spacing: 8) {
            Text("İzinler").font(.system(size: 13, weight: .semibold))
            ForEach(SitePermission.allCases) { kind in
                HStack {
                    Label(kind.title, systemImage: kind.symbol).font(.system(size: 13))
                    Spacer()
                    Picker(kind.title, selection: Binding(get: { store.decision(kind, for: site) }, set: { browser.setPermission($0, kind, for: site) })) {
                        Text("Sor").tag(SitePermissions.Decision?.none)
                        Text("İzin ver").tag(SitePermissions.Decision?.some(.allow))
                        Text("Engelle").tag(SitePermissions.Decision?.some(.block))
                    }
                    .labelsHidden().fixedSize()
                }
            }
            if browser.isTemporary { Text("Geçici pencere kapanınca hepsi unutulur.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}

/// Yüklü sitenin penceresinde adres çubuğu ve kilit yoktur; izinler bu düğmeden görülür.
struct SitePermissionButton: View {
    let browser: Browser
    @State private var isShown = false

    var body: some View {
        if let origin = SiteOrigin(browser.active.url), origin.canRemember {
            IconButton("hand.raised", "Site izinleri") { isShown.toggle() }
                .popover(isPresented: $isShown, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(origin.name).font(.system(size: 12)).foregroundStyle(.secondary)
                        SitePermissionRows(browser: browser, site: origin.key)
                    }
                    .padding(16).frame(width: 300)
                }
        }
    }
}

extension Browser {
    /// Kararı değiştirir; izin geri alındıysa o sitenin açık sayfalarında kamera ve mikrofon hemen kapanır.
    func setPermission(_ decision: SitePermissions.Decision?, _ kind: SitePermission, for site: String) {
        permissions.set(decision, kind, for: site)
        guard decision != .allow else { return }
        for tab in tabs where SiteOrigin(tab.webView?.url)?.key == site {
            if kind == .camera { tab.webView?.setCameraCaptureState(.none) }
            if kind == .microphone { tab.webView?.setMicrophoneCaptureState(.none) }
        }
    }
}

/// Ayarlar › Site İzinleri
struct SitePermissionSettings: View {
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let store = manager.sitePermissions
        Form {
            Section {
                if store.saved.isEmpty { Text("İzin verdiğin ya da engellediğin site yok").foregroundStyle(.secondary) }
                ForEach(store.saved.keys.sorted(), id: \.self) { site in
                    ForEach(SitePermission.allCases.filter { store.saved[site]?[$0] != nil }) { kind in
                        HStack(spacing: 10) {
                            Image(systemName: kind.symbol).foregroundStyle(.secondary).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site)
                                Text(kind.title).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("\(site), \(kind.title)", selection: Binding(get: { store.decision(kind, for: site) ?? .block }, set: { change($0, kind, site) })) {
                                Text("İzin ver").tag(SitePermissions.Decision.allow)
                                Text("Engelle").tag(SitePermissions.Decision.block)
                            }
                            .labelsHidden().fixedSize()
                            Button { change(nil, kind, site) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("\(site) sitesinin \(kind.title) kararını sil")
                                .help("Kararı sil; site isteyince yeniden sorulur")
                        }
                    }
                }
            } header: { Text("Sitelerin izinleri") } footer: {
                Text("Bir site konumunu, kameranı ya da mikrofonunu kullanmak ya da bildirim göndermek isteyince WoxBrowser sorar ve kararını o site için hatırlar. Kararı buradan ya da adres çubuğundaki kilit simgesinden değiştirebilirsin. Geçici pencerede verdiğin izinler saklanmaz. Yüklediğin site uygulamalarının izinleri kendi pencerelerindeki el simgesindedir.")
            }
            Section {
                LabeledContent("Konum") { Button("Sistem Ayarları'nı Aç") { open("Privacy_LocationServices") } }
                LabeledContent("Kamera") { Button("Sistem Ayarları'nı Aç") { open("Privacy_Camera") } }
                LabeledContent("Mikrofon") { Button("Sistem Ayarları'nı Aç") { open("Privacy_Microphone") } }
                LabeledContent("Bildirimler") { Button("Sistem Ayarları'nı Aç") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) } }
            } header: { Text("macOS izinleri") } footer: {
                Text("Siteye izin versen de macOS'in WoxBrowser'a izin vermesi gerekir; ilk kullanımda macOS kendisi sorar.")
            }
        }
    }

    private func change(_ decision: SitePermissions.Decision?, _ kind: SitePermission, _ site: String) {
        manager.sitePermissions.set(decision, kind, for: site)
        // Açık sayfalardaki kamera ve mikrofon da kapansın.
        if decision != .allow { for (_, browser) in manager.openBrowsers where browser.permissions === manager.sitePermissions { browser.setPermission(decision, kind, for: site) } }
    }

    private func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
