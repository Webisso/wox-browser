import SwiftUI

/// Geri, ileri, yenile ve adres çubuğu.
struct Toolbar: View {
    let profileID: Profile.ID
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let tab = browser.active
        HStack(spacing: 4) {
            IconButton("chevron.left", "Geri", enabled: tab.canGoBack) { tab.goBack() }
            IconButton("chevron.right", "İleri", enabled: tab.canGoForward) { tab.goForward() }
            if tab.isLoading {
                IconButton("xmark", "Durdur") { tab.stop() }
            } else {
                IconButton("arrow.clockwise", "Yenile", enabled: tab.url != nil) { tab.reload() }
            }

            let environment = browser.environment
            HStack(spacing: 4) {
                SecurityButton(browser: browser)
                if let color = environment.color {
                    Text(environment.name).font(.system(size: 10, weight: .bold))
                        .foregroundStyle(environment == .test ? .black : .white)
                        .padding(.horizontal, 7).frame(height: 18)
                        .background(environment == .test ? color : color.mix(with: .black, by: 0.2), in: .capsule)
                        .accessibilityLabel("Ortam: \(environment.name)")
                }
                AddressField(
                    tab: tab,
                    text: tab.url?.absoluteString ?? "",
                    focusRequest: browser.addressFocusRequest,
                    browser: browser,
                    suggester: browser.suggester,
                    onSubmit: { browser.open(address: $0); DispatchQueue.main.async { browser.focusPage() } },
                    onOpen: { browser.active.load($0); DispatchQueue.main.async { browser.focusPage() } },
                    onCancel: { browser.focusPage() }
                )
                let zoom = browser.zoom(for: tab.url)
                if zoom != 1 {
                    Button("%\(Int((zoom * 100).rounded()))") { browser.zoom(0) }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                        .help("Gerçek boyuta dön")
                }
                if tab.internalPage == nil { WebAppButton(browser: browser, store: manager.webApps) }
                if !browser.isTemporary, tab.internalPage == nil { StarMenu() }
            }
            .padding(.leading, environment.color == nil && tab.security == .hidden ? 12 : 6)
            .padding(.trailing, 4)
            .frame(height: 28)
            .background(.quaternary.opacity(0.6), in: .capsule)
            .overlay(alignment: .top) { SuggestionList(suggester: browser.suggester).fixedSize(horizontal: false, vertical: true).offset(y: 34) }
            .padding(.horizontal, 4)
            .zIndex(1)

            DownloadsButton()

            IconButton("speedometer", browser.showsSpeed ? "Hız testini kapat" : "İnternet hız testi", selected: browser.showsSpeed) { browser.showsSpeed.toggle() }

            IconMenu { PageToolsMenuItems(browser: browser, manager: manager) } label: {
                Image(systemName: "wand.and.stars").font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28).contentShape(.circle)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("Araçlar")
            .accessibilityLabel("Araçlar")

            IconMenu { DeveloperMenuItems(browser: browser) } label: {
                Image(systemName: "hammer").font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28).contentShape(.circle)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("Geliştirici")
            .accessibilityLabel("Geliştirici")

            MainMenuButton(browser: browser, manager: manager)

            SSHButton()

            SQLButton()

            IconButton("sparkles", browser.showsChat ? "Claude panelini kapat" : "Claude ile sohbet et", selected: browser.showsChat) { browser.showsChat.toggle() }

            IconButton("photo", browser.showsImages ? "Görsel panelini kapat" : "Yapay zekâ ile görsel üret ve düzenle", selected: browser.showsImages) { browser.showsImages.toggle() }

            ProfileMenu(profileID: profileID)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .overlay(alignment: .bottomLeading) {
            if tab.isLoading {
                GeometryReader { g in
                    Rectangle().fill(.tint).frame(width: g.size.width * tab.progress)
                }
                .frame(height: 2)
            }
        }
    }
}

/// Pencerenin profili; menüsünden diğer profiller ve ayarlar açılır.
struct ProfileMenu: View {
    let profileID: Profile.ID
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let profile = manager.profile(profileID)
        IconMenu {
            ProfileMenuItems(manager: manager, checked: profileID)
            Divider()
            Button("Ayarlar…", systemImage: "gearshape") { manager.showSettings() }
        } label: {
            HStack(spacing: 5) {
                if let profile { ProfileAvatar(profile: profile, size: 20) }
                Text(profile?.name ?? "").font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .padding(.leading, 4).padding(.trailing, 10)
            .frame(height: 28)
            .frame(maxWidth: 150)
            .background(.quaternary.opacity(0.6), in: .capsule)
            .contentShape(.capsule)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help("Profil: \(profile?.name ?? "")")
        .accessibilityLabel("Profil: \(profile?.name ?? "")")
    }
}

struct ProfileMenuItems: View {
    let manager: ProfileManager
    let checked: Profile.ID?

    var body: some View {
        ForEach(manager.profiles) { p in
            Toggle(isOn: Binding(get: { p.id == checked }, set: { _ in manager.openWindow(p.id) })) {
                Label { Text(p.name) } icon: { if let image = ProfilePhoto.menuImage(p, manager) { Image(nsImage: image) } }
            }
        }
        Divider()
        Button("Yeni Geçici Pencere", systemImage: "eyeglasses") { manager.openTemporaryWindow() }
        Button("Yeni Profil…", systemImage: "person.badge.plus") { manager.askForNewProfile() }
        Button("Profilleri Yönet…", systemImage: "person.2") { manager.showSettings(.profiles) }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let enabled: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    init(_ symbol: String, _ label: String, enabled: Bool = true, selected: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.enabled = enabled
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.quaternary.opacity((hovering && enabled) || selected ? 1 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
