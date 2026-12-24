import SwiftUI

/// Yeni sekmede açılan yerleşik sayfa: arama kutusu ve yer işaretleri. Otomatik bölüm yoktur.
struct StartPage: View {
    let profile: Profile?
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @Environment(\.colorScheme) private var systemScheme
    @State private var query = ""

    var body: some View {
        let color = profile?.color
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 8) {
                    Text(browser.isTemporary ? "Geçici Pencere" : profile?.name ?? "WoxBrowser")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                    if browser.isTemporary {
                        Text("Çerezler, oturumlar ve geçmiş bu pencere kapanınca silinir. İndirdiğin dosyalar kalır.").foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("\(browser.settings.values.searchEngine.name) ile ara veya adres yaz", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 15))
                        .onSubmit { browser.open(address: query) }
                }
                .padding(.horizontal, 16)
                .frame(height: 42)
                .frame(maxWidth: 520)
                .background(.quaternary.opacity(0.7), in: .capsule)

                if browser.settings.values.showsLocalServers { localServers }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 12)], spacing: 16) {
                    ForEach(browser.bookmarks.items) { tile($0) }
                }
                .frame(maxWidth: 720)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 70)
            .frame(maxWidth: .infinity)
        }
        .background {
            let base = color ?? Color(nsColor: .windowBackgroundColor)
            base.overlay(color == nil ? .clear : .black.opacity(0.08))
        }
        .environment(\.colorScheme, color.map { $0.needsLightText ? .dark : .light } ?? systemScheme)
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

    @ViewBuilder private func tile(_ b: Bookmark) -> some View {
        if let children = b.children {
            Menu { BookmarkMenu(items: children) } label: {
                TileLabel(title: b.title) {
                    Image(systemName: "folder.fill").font(.system(size: 26))
                        .foregroundStyle(b.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        } else if let url = b.url {
            Button { browser.open(bookmark: url) } label: {
                TileLabel(title: b.title) { SiteIcon(url: url, title: b.title, size: 30) }
            }
            .buttonStyle(.plain)
            .help(url.absoluteString)
        }
    }
}

private struct TileLabel<Icon: View>: View {
    let title: String
    @ViewBuilder let icon: Icon
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 7) {
            icon.frame(width: 56, height: 56)
                .background(.quaternary.opacity(hovering ? 1 : 0.6), in: .rect(cornerRadius: 14))
            Text(title).font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
        .frame(width: 92)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}
