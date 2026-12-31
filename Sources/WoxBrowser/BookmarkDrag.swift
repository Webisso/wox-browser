import SwiftUI
import UniformTypeIdentifiers

/// Yer işaretlerini sürükleyerek sıralama, klasöre koyma ve klasörden çıkarma.
enum BookmarkDrag {
    static let type = UTType(exportedAs: "local.woxbrowser.bookmark")
    /// Sürüklenen öğe ve ait olduğu liste; başka profilin listesine bırakılamaz.
    static var current: (store: ObjectIdentifier, id: Bookmark.ID)?

    static func start(_ id: Bookmark.ID, _ store: BookmarkStore) -> NSItemProvider {
        current = (ObjectIdentifier(store), id)
        let p = NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(id.uuidString.utf8), nil)
            return nil
        }
        return p
    }
}

/// Bırakılacak yer. `index` yoksa `parent` klasörünün sonu.
struct BookmarkTarget: Equatable {
    var parent: Bookmark.ID?
    var index: Int?

    /// Klasörün ortası içine, kenarları yanına bırakır. `position` 0 (baş) ile 1 (son) arasıdır.
    static func at(_ position: CGFloat, over item: Bookmark, in store: BookmarkStore) -> BookmarkTarget? {
        guard let place = store.location(of: item.id) else { return nil }
        if item.isFolder, position > 0.25, position < 0.75 { return BookmarkTarget(parent: item.id) }
        return BookmarkTarget(parent: place.parent, index: place.index + (position < 0.5 ? 0 : 1))
    }
}

private struct BookmarkDrop: DropDelegate {
    let store: BookmarkStore
    let target: (CGPoint) -> BookmarkTarget?

    private var dragged: Bookmark.ID? {
        BookmarkDrag.current.flatMap { $0.store == ObjectIdentifier(store) ? $0.id : nil }
    }

    func validateDrop(info: DropInfo) -> Bool { dragged != nil && info.hasItemsConforming(to: [BookmarkDrag.type]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let t = dragged.flatMap { id in target(info.location).flatMap { store.canMove(id, to: $0) ? $0 : nil } }
        if store.dropTarget != t { store.dropTarget = t }
        return DropProposal(operation: t == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { store.dropTarget = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { store.dropTarget = nil; BookmarkDrag.current = nil }
        guard let id = dragged, let t = target(info.location) else { return false }
        return withAnimation(.snappy(duration: 0.2)) { store.move(id, to: t) }
    }
}

extension View {
    /// Öğe hem sürüklenir hem üstüne bırakılır; `length` bırakma yönündeki boyudur.
    func bookmarkDrag(_ item: Bookmark, in store: BookmarkStore, length: CGFloat, axis: Axis) -> some View {
        let place = store.location(of: item.id), target = store.dropTarget
        let isInto = target != nil && target == BookmarkTarget(parent: item.id)
        let before = place != nil && target == BookmarkTarget(parent: place?.parent, index: place?.index)
        let isLast = place.map { $0.index == $0.count - 1 } ?? false
        let after = isLast && target == BookmarkTarget(parent: place?.parent, index: place.map { $0.index + 1 })
        return onDrag { BookmarkDrag.start(item.id, store) }
            .overlay { if isInto { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
            .overlay(alignment: axis == .horizontal ? .leading : .top) { if before { DropLine(axis: axis) } }
            .overlay(alignment: axis == .horizontal ? .trailing : .bottom) { if after { DropLine(axis: axis) } }
            .onDrop(of: [BookmarkDrag.type], delegate: BookmarkDrop(store: store) { p in
                .at((axis == .horizontal ? p.x : p.y) / max(length, 1), over: item, in: store)
            })
    }

    /// Boş alana bırakınca verilen yere koyar.
    func bookmarkDrop(_ target: BookmarkTarget, in store: BookmarkStore) -> some View {
        onDrop(of: [BookmarkDrag.type], delegate: BookmarkDrop(store: store) { _ in target })
    }
}

private struct DropLine: View {
    let axis: Axis

    var body: some View {
        Capsule().fill(.tint).frame(width: axis == .horizontal ? 3 : nil, height: axis == .horizontal ? nil : 3).allowsHitTesting(false)
    }
}

/// Klasörün açılan listesi. Alt klasörler yerinde açılır; öğeler listede ya da çubuğa sürüklenebilir.
struct FolderList: View {
    /// Yoksa çubuğa sığmayanlar gösterilir.
    let folder: Bookmark.ID?
    var skipping = 0
    let close: () -> Void
    @Environment(Browser.self) private var browser
    @State private var expanded: Set<Bookmark.ID> = []

    struct Row: Identifiable {
        let item: Bookmark
        let depth: Int
        var id: Bookmark.ID { item.id }
    }

    static func rows(_ list: [Bookmark], expanded: Set<Bookmark.ID>, depth: Int = 0) -> [Row] {
        list.flatMap { b in
            [Row(item: b, depth: depth)] + (expanded.contains(b.id) ? rows(b.children ?? [], expanded: expanded, depth: depth + 1) : [])
        }
    }

    static let rowHeight: CGFloat = 32

    var body: some View {
        let store = browser.bookmarks
        let list = folder.flatMap(store.item)?.children ?? (folder == nil ? Array(store.items.dropFirst(skipping)) : [])
        let rows = Self.rows(list, expanded: expanded)
        ScrollView {
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text("Boş klasör. Bir yer işaretini buraya sürükle.").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).frame(height: 52)
                }
                ForEach(rows) { FolderRow(row: $0, isExpanded: expanded.contains($0.id), browser: browser, tap: tap) }
                Color.clear.frame(height: 8).contentShape(.rect)
            }
            .contentShape(.rect)
            .bookmarkDrop(BookmarkTarget(parent: folder, index: folder == nil ? store.items.count : nil), in: store)
            .padding(6)
        }
        .frame(width: 290, height: min(460, CGFloat(max(rows.count, 1)) * Self.rowHeight + (rows.isEmpty ? 40 : 20)))
    }

    private func tap(_ b: Bookmark) {
        if b.isFolder {
            withAnimation(.snappy(duration: 0.2)) { if expanded.remove(b.id) == nil { expanded.insert(b.id) } }
        } else if let url = b.url {
            close()
            browser.open(bookmark: url)
        }
    }
}

private struct FolderRow: View {
    let row: FolderList.Row
    let isExpanded: Bool
    let browser: Browser
    let tap: (Bookmark) -> Void
    @State private var hovering = false

    var body: some View {
        let b = row.item
        HStack(spacing: 9) {
            if b.isFolder {
                Image(systemName: "folder.fill").font(.system(size: 13)).frame(width: 16)
                    .foregroundStyle(b.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
            } else {
                SiteIcon(url: b.url, title: b.title)
            }
            Text(b.displayName).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            if b.isFolder {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
        }
        .padding(.leading, 8 + CGFloat(row.depth) * 18).padding(.trailing, 10)
        .frame(height: FolderList.rowHeight)
        .background(.quaternary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { tap(b) }
        .bookmarkDrag(b, in: browser.bookmarks, length: FolderList.rowHeight, axis: .vertical)
        .contextMenu { BookmarkItemMenu(item: b, browser: browser) }
        .help(b.url?.absoluteString ?? b.displayName)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(b.displayName)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(b) }
    }
}

/// Bir yer işaretinin sağ tık menüsü.
struct BookmarkItemMenu: View {
    let item: Bookmark
    let browser: Browser

    var body: some View {
        let store = browser.bookmarks
        if let url = item.url {
            Button("Yeni Sekmede Aç") { browser.newTab(url: url) }
            Divider()
        } else {
            Button("Tümünü Yeni Sekmelerde Aç (\(item.links.count))") { BookmarkEditor.openAll(item, in: browser) }.disabled(item.links.isEmpty)
            Divider()
            FolderColorMenu(folder: item, store: store)
        }
        Button(item.isFolder ? "Yeniden Adlandır…" : "Düzenle…") { BookmarkEditor.edit(item, in: store) }
        BookmarkMoveMenu(item: item, store: store)
        Button("Sil") { BookmarkEditor.delete(item, in: store) }
        Divider()
        Button("Yeni Klasör…") { BookmarkEditor.newFolder(in: store) }
    }
}

/// Sürüklemeden taşımak için.
struct BookmarkMoveMenu: View {
    let item: Bookmark
    let store: BookmarkStore

    var body: some View {
        let bar = BookmarkTarget(parent: nil, index: store.items.count)
        Menu("Taşı") {
            Button("Yer İşareti Çubuğu") { store.move(item.id, to: bar) }.disabled(store.location(of: item.id)?.parent == nil)
            ForEach(store.folders.filter { store.canMove(item.id, to: BookmarkTarget(parent: $0.id)) }) { f in
                Button(f.path) { store.move(item.id, to: BookmarkTarget(parent: f.id)) }.disabled(store.location(of: item.id)?.parent == f.id)
            }
        }
    }
}
