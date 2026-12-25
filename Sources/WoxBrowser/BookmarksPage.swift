import SwiftUI

/// `wox://yer-isaretleri`: klasörler solda, içindekiler sağda.
struct BookmarksPage: View {
    @Environment(Browser.self) private var browser
    /// Yoksa çubuk.
    @State private var folder: Bookmark.ID?
    @State private var selection: Set<Bookmark.ID> = []
    @State private var query = ""

    struct Match: Identifiable {
        let item: Bookmark
        /// Aramada bulunduğu klasör.
        let path: String
        var id: Bookmark.ID { item.id }
    }

    /// Bütün klasörlerde adı ya da adresi eşleşenler.
    static func search(_ query: String, in list: [Bookmark], path: String = "") -> [Match] {
        let q = PaletteSearch.fold(query)
        return list.flatMap { b -> [Match] in
            let hit = PaletteSearch.fold(b.displayName).contains(q) || b.url.map { PaletteSearch.fold($0.absoluteString).contains(q) } == true
            let inner = b.children.map { search(query, in: $0, path: path.isEmpty ? b.displayName : "\(path) / \(b.displayName)") } ?? []
            return (hit ? [Match(item: b, path: path)] : []) + inner
        }
    }

    var body: some View {
        if browser.isTemporary {
            ContentUnavailableView("Geçici pencerede yer işareti tutulmaz", systemImage: "star.slash").frame(maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                toolbar.padding(.horizontal, 16).padding(.bottom, 20)
                HStack(spacing: 24) {
                    folders.frame(width: 230)
                    contents
                }
            }
        }
    }

    private var store: BookmarkStore { browser.bookmarks }
    /// Silinen klasör açık kalmasın.
    private var open: Bookmark? { folder.flatMap(store.item) }

    private var toolbar: some View {
        HStack(spacing: 12) {
            PageSearchField(prompt: "Yer işaretlerinde ara", text: $query)
            Button("Yeni Klasör…") { BookmarkEditor.newFolder(in: store, parent: open?.id) }
            Button("Ekle…") { BookmarkEditor.newLink(in: store, parent: open?.id) }
            Button("İçe Aktar…") { BookmarkImporter.run(into: browser) }
            Button("Dışa Aktar…") { BookmarkImporter.export(from: browser) }.disabled(store.items.isEmpty)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var folders: some View {
        ScrollView {
            VStack(spacing: 2) {
                folderRow(nil, depth: 0)
                ForEach(Self.tree(store.items)) { folderRow($0.item, depth: $0.depth + 1) }
            }
            .padding(.leading, 8)
        }
    }

    /// Yalnızca klasörler, derinlikleriyle.
    static func tree(_ list: [Bookmark], depth: Int = 0) -> [FolderList.Row] {
        list.filter(\.isFolder).flatMap { [FolderList.Row(item: $0, depth: depth)] + tree($0.children ?? [], depth: depth + 1) }
    }

    private func folderRow(_ b: Bookmark?, depth: Int) -> some View {
        let isOpen = open?.id == b?.id && query.isEmpty
        let isTarget = store.dropTarget != nil && store.dropTarget == BookmarkTarget(parent: b?.id)
        return Button { folder = b?.id; query = ""; selection = [] } label: {
            HStack(spacing: 9) {
                Image(systemName: b == nil ? "star.fill" : "folder.fill").frame(width: 18)
                    .foregroundStyle(b?.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                Text(b?.displayName ?? "Yer İşareti Çubuğu").lineLimit(1)
                Spacer(minLength: 4)
                Text("\(b?.linkCount ?? store.items.reduce(0) { $0 + $1.linkCount })").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.system(size: 14))
            .padding(.leading, 10 + CGFloat(depth) * 14).padding(.trailing, 10).frame(height: 36)
            .background(.quaternary.opacity(isOpen ? 1 : 0), in: .rect(cornerRadius: 9))
            .overlay { if isTarget { RoundedRectangle(cornerRadius: 9).strokeBorder(.tint, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .bookmarkDrop(BookmarkTarget(parent: b?.id), in: store)
        .contextMenu { if let b { BookmarkItemMenu(item: b, browser: browser) } }
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private var contents: some View {
        let rows = query.isEmpty ? (open?.children ?? store.items).map { Match(item: $0, path: "") } : Self.search(query, in: store.items)
        return List(selection: $selection) {
            ForEach(rows) { row($0).tag($0.id) }
        }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: Bookmark.ID.self) { menu($0) } primaryAction: { openItems($0) }
        .onDeleteCommand { delete(selection) }
        .overlay {
            if rows.isEmpty {
                if !query.isEmpty {
                    ContentUnavailableView("Sonuç yok", systemImage: "magnifyingglass")
                } else if store.items.isEmpty {
                    ContentUnavailableView {
                        Label("Henüz yer işareti yok", systemImage: "star")
                    } description: {
                        Text("Chrome'dan ya da Safari'den dışa aktardığın HTML dosyasını içe aktarabilirsin.")
                    } actions: { Button("İçe Aktar…") { BookmarkImporter.run(into: browser) } }
                } else {
                    ContentUnavailableView("Boş klasör", systemImage: "folder", description: Text("Yer işaretlerini buraya sürükleyebilirsin."))
                }
            }
        }
    }

    private func row(_ m: Match) -> some View {
        let b = m.item
        return HStack(spacing: 14) {
            if b.isFolder {
                Image(systemName: "folder.fill").font(.system(size: 19)).frame(width: 24)
                    .foregroundStyle(b.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
            } else {
                SiteIcon(url: b.url, title: b.title, size: 24)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(b.displayName).font(.system(size: 14)).lineLimit(1)
                Text([m.path, b.url?.host(percentEncoded: false) ?? "\(b.linkCount) yer işareti"].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 48)
        .contentShape(.rect)
        .bookmarkDrag(b, in: store, length: 48, axis: .vertical)
        .listRowSeparator(.hidden)
        .help(b.url?.absoluteString ?? b.displayName)
    }

    @ViewBuilder private func menu(_ ids: Set<Bookmark.ID>) -> some View {
        let items = ids.compactMap(store.item)
        if items.count == 1, let b = items.first {
            if b.isFolder { Button("Klasörü Aç") { openItems(ids) } }
            BookmarkItemMenu(item: b, browser: browser)
        } else if items.count > 1 {
            Button("Yeni Sekmelerde Aç") { for b in items { if let url = b.url { browser.newTab(url: url, select: false) } } }
            Menu("Taşı") {
                Button("Yer İşareti Çubuğu") { move(ids, to: nil) }
                ForEach(store.folders) { f in Button(f.path) { move(ids, to: f.id) } }
            }
            Divider()
            Button("\(items.count) Öğeyi Sil…") { delete(ids) }
        }
    }

    private func move(_ ids: Set<Bookmark.ID>, to folder: Bookmark.ID?) {
        for id in ids { store.move(id, to: BookmarkTarget(parent: folder)) }
        selection = []
    }

    private func delete(_ ids: Set<Bookmark.ID>) {
        BookmarkEditor.delete(ids, in: store)
        selection = selection.filter { store.item($0) != nil }
    }

    /// Çift tıklama: klasörü burada, yer işaretini yeni sekmede açar.
    private func openItems(_ ids: Set<Bookmark.ID>) {
        let items = ids.compactMap(store.item)
        if items.count == 1, items[0].isFolder {
            folder = items[0].id
            query = ""
            selection = []
        } else {
            for b in items { if let url = b.url { browser.newTab(url: url, select: items.count == 1) } }
        }
    }
}
