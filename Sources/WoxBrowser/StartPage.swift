import SwiftUI

/// Yeni sekmede açılan yerleşik sayfa: arama kutusu, favoriler ve yer işaretleri. Otomatik bölüm yoktur.
struct StartPage: View {
    let profile: Profile?
    let start: StartStore
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @Environment(\.colorScheme) private var systemScheme
    @State private var suggester = AddressSuggester()
    @State private var isDesigning = false

    var body: some View {
        let design = start.design
        let color = design.color.flatMap { Color(hex: $0) } ?? profile?.color
        let columns = [GridItem(.adaptive(minimum: design.cardSize.width, maximum: design.cardSize.width + 20), spacing: 14)]
        ScrollView {
            VStack(spacing: 28) {
                if design.showsTitle || browser.isTemporary {
                    VStack(spacing: 8) {
                        if let profile, profile.photo != nil { ProfileAvatar(profile: profile, size: 72).padding(.bottom, 4) }
                        Text(browser.isTemporary ? "Geçici Pencere" : profile?.name ?? "WoxBrowser")
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                        if browser.isTemporary {
                            Text("Çerezler, oturumlar ve geçmiş bu pencere kapanınca silinir. İndirdiğin dosyalar kalır.").foregroundStyle(.secondary)
                        }
                    }
                }
                if design.showsWidgets, !design.widgets.isEmpty, !browser.isTemporary { WidgetBoard(start: start) }
                if design.showsSearch { search.zIndex(1) }
                if browser.settings.values.showsLocalServers { localServers }
                if design.showsFavorites, !browser.isTemporary {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(start.favorites.items) { FavoriteCard(item: $0, start: start, browser: browser) }
                        Button { BookmarkEditor.newFavorite(in: browser) } label: {
                            TileLabel(title: "Favori ekle", size: design.cardSize) {
                                Image(systemName: "plus").font(.system(size: design.cardSize.side * 0.32, weight: .medium)).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: 760)
                }
                if design.showsBookmarks, !browser.bookmarks.items.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        if design.showsFavorites { Text("Yer İşaretleri").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 10) }
                        LazyVGrid(columns: columns, spacing: 18) { ForEach(browser.bookmarks.items) { tile($0, design.cardSize) } }
                    }
                    .frame(maxWidth: 760)
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 70)
            .frame(maxWidth: .infinity)
        }
        .background {
            let base = color ?? Color(nsColor: .windowBackgroundColor)
            if design.isGradient {
                let isDark = color?.needsLightText ?? (systemScheme == .dark)
                LinearGradient(colors: [base.mix(with: .white, by: isDark ? 0.16 : 0.5), base, base.mix(with: .black, by: isDark ? 0.35 : 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                base.overlay(color == nil || design.color != nil ? .clear : .black.opacity(0.08))
            }
        }
        .overlay(alignment: .topTrailing) { quickLinks }
        .overlay(alignment: .bottomTrailing) {
            if !browser.isTemporary {
                Button { isDesigning.toggle() } label: {
                    Image(systemName: "paintbrush").font(.system(size: 16, weight: .medium)).frame(width: 42, height: 42)
                        .background(.regularMaterial, in: .circle).overlay { Circle().strokeBorder(.quaternary) }.contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help("Yeni sekmeyi düzenle").accessibilityLabel("Yeni sekmeyi düzenle")
                .popover(isPresented: $isDesigning, arrowEdge: .top) {
                    // Kutunun yazıları sayfanın değil sistemin temasına uyar.
                    StartDesigner(start: start, settings: browser.settings) {
                        isDesigning = false
                        manager.showSettings(.widgets)
                    }
                    .environment(\.colorScheme, systemScheme)
                }
                .padding(22)
            }
        }
        .environment(\.colorScheme, color.map { $0.needsLightText ? .dark : .light } ?? systemScheme)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            AddressField(
                tab: browser.active, place: .startPage, text: "", focusRequest: 0, browser: browser, suggester: suggester,
                placeholder: "\(browser.settings.values.searchEngine.name) ile ara veya adres yaz", fontSize: 15,
                onSubmit: { browser.open(address: $0) },
                onOpen: { browser.open(bookmark: $0) },
                onCancel: {}
            )
        }
        .padding(.horizontal, 16)
        .frame(height: 42)
        .frame(maxWidth: 520)
        .background(.quaternary.opacity(0.7), in: .capsule)
        .overlay(alignment: .top) { SuggestionList(suggester: suggester).fixedSize(horizontal: false, vertical: true).offset(y: 48) }
    }

    /// Sağ üstteki Gmail, Drive ve Meet yazıları; bu sekmede açılır.
    private var quickLinks: some View {
        HStack(spacing: 4) {
            ForEach(QuickLink.allCases.filter(start.design.quickLinks.contains)) { link in
                QuickLinkButton(link: link) { browser.open(bookmark: link.url) }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }

    /// Çalışan sunucu yoksa hiç yer kaplamaz.
    private var localServers: some View {
        let servers = manager.localServers.servers
        return VStack(spacing: 0) {
            ForEach(servers) { s in
                if s.id != servers.first?.id { Divider().padding(.leading, 40) }
                Button { browser.open(bookmark: s.url) } label: {
                    HStack(spacing: 10) {
                        Circle().fill(.green).frame(width: 8, height: 8).frame(width: 20)
                        Text(verbatim: "localhost:\(s.port)").font(.system(size: 13, weight: .medium, design: .monospaced))
                        Text(s.title ?? "").lineLimit(1).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text([s.project, s.command].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("localhost \(s.port), \(s.title ?? s.project)")
            }
        }
        .frame(maxWidth: 620)
        .background(.quaternary.opacity(servers.isEmpty ? 0 : 0.5), in: .rect(cornerRadius: 12))
        .task {
            // Sayfa görünürken yeni açılan veya kapanan sunucuları izle.
            while !Task.isCancelled {
                await manager.localServers.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    @ViewBuilder private func tile(_ b: Bookmark, _ size: StartDesign.CardSize) -> some View {
        if let children = b.children {
            IconMenu { BookmarkMenu(items: children) } label: {
                TileLabel(title: b.displayName, size: size) {
                    Image(systemName: "folder.fill").font(.system(size: size.side * 0.46))
                        .foregroundStyle(b.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        } else if let url = b.url {
            Button { browser.open(bookmark: url) } label: {
                TileLabel(title: b.displayName, size: size) { SiteIcon(url: url, title: b.title, size: size.side * 0.53) }
            }
            .buttonStyle(.plain)
            .help(url.absoluteString)
        }
    }
}

private struct QuickLinkButton: View {
    let link: QuickLink
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(link.name).font(.system(size: 13)).underline(hovering)
                .padding(.horizontal, 8).padding(.vertical, 6).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(link.url.host() ?? "")
    }
}

/// Silinebilen, düzenlenebilen ve sürüklenerek sıralanan favori.
private struct FavoriteCard: View {
    let item: Bookmark
    let start: StartStore
    let browser: Browser
    @State private var hovering = false

    var body: some View {
        let size = start.design.cardSize
        TileLabel(title: item.displayName, size: size) { SiteIcon(url: item.url, title: item.title, size: size.side * 0.53) }
            .onTapGesture(perform: open)
            .bookmarkDrag(item, in: start.favorites, length: size.width, axis: .horizontal)
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: remove) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20)
                            .background(.regularMaterial, in: .circle).overlay { Circle().strokeBorder(.quaternary) }.contentShape(.circle)
                    }
                    .buttonStyle(.plain).help("Favoriyi sil").offset(x: -8, y: -6)
                }
            }
            .onHover { hovering = $0 }
            .contextMenu {
                if let url = item.url { Button("Yeni Sekmede Aç") { browser.newTab(url: url) } }
                Button("Düzenle…") { BookmarkEditor.edit(item, in: start.favorites) }
                Button("Sil", action: remove)
            }
            .help(item.url?.absoluteString ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.displayName)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
            .accessibilityAction(named: "Sil", remove)
    }

    private func open() { if let url = item.url { browser.open(bookmark: url) } }
    private func remove() { withAnimation(.snappy(duration: 0.2)) { start.favorites.remove(item.id) } }
}

private struct TileLabel<Icon: View>: View {
    let title: String
    var size = StartDesign.CardSize.medium
    @ViewBuilder let icon: Icon
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 8) {
            icon.frame(width: size.side, height: size.side)
                .background(.quaternary.opacity(hovering ? 1 : 0.6), in: .rect(cornerRadius: size.side * 0.25))
            Text(title).font(.system(size: size == .large ? 13 : 12)).lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 32, alignment: .top)
        }
        .frame(width: size.width)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}
