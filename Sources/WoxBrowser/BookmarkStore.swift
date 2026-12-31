import Foundation
import Observation

/// Yer işareti ya da klasör. `children` varsa klasördür.
struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: URL?
    var children: [Bookmark]?
    /// Yalnızca klasörlerde kullanılır.
    var color: FolderColor?

    var isFolder: Bool { children != nil }
    /// Adsız yer işaretlerinin menü ve listelerde görünen adı.
    var displayName: String {
        if !title.isEmpty { return title }
        return isFolder ? "Adsız klasör" : url?.host(percentEncoded: false) ?? url?.absoluteString ?? "Adsız"
    }
    /// Klasörün içindeki (alt klasörler dahil) adres sayısı.
    var linkCount: Int { children?.reduce(0) { $0 + $1.linkCount } ?? 1 }
    /// Aynı adresler, göründükleri sırayla.
    var links: [URL] { children?.flatMap(\.links) ?? url.map { [$0] } ?? [] }

    static func link(_ title: String, _ url: URL) -> Bookmark { Bookmark(title: title, url: url) }
    static func folder(_ title: String, _ children: [Bookmark] = []) -> Bookmark { Bookmark(title: title, children: children) }
}

@Observable
final class BookmarkStore {
    private(set) var items: [Bookmark]
    /// Sürüklenen öğenin bırakılacağı yer; çubuk ve listeler burada çizgi gösterir.
    var dropTarget: BookmarkTarget?
    @ObservationIgnored private let file: JSONFile<[Bookmark]>?
    /// Diske yazılamazsa çağrılır.
    @ObservationIgnored var onError: ((String) -> Void)?

    init(file: JSONFile<[Bookmark]>? = nil) {
        self.file = file
        items = file?.load() ?? []
    }

    struct FolderChoice: Identifiable {
        let id: Bookmark.ID
        let path: String
    }

    /// Bütün klasörler, "Üst / Alt" biçiminde yollarıyla.
    var folders: [FolderChoice] {
        func walk(_ list: [Bookmark], _ prefix: String) -> [FolderChoice] {
            list.flatMap { b -> [FolderChoice] in
                guard let children = b.children else { return [] }
                return [FolderChoice(id: b.id, path: prefix + b.displayName)] + walk(children, prefix + b.displayName + " / ")
            }
        }
        return walk(items, "")
    }

    func item(_ id: Bookmark.ID) -> Bookmark? {
        func find(_ list: [Bookmark]) -> Bookmark? {
            for b in list { if b.id == id { return b }; if let f = find(b.children ?? []) { return f } }
            return nil
        }
        return find(items)
    }

    /// Öğenin klasörü (çubuktaysa nil), sırası ve oradaki öğe sayısı.
    func location(of id: Bookmark.ID) -> (parent: Bookmark.ID?, index: Int, count: Int)? {
        func find(_ list: [Bookmark], _ parent: Bookmark.ID?) -> (Bookmark.ID?, Int, Int)? {
            if let i = list.firstIndex(where: { $0.id == id }) { return (parent, i, list.count) }
            for b in list { if let f = find(b.children ?? [], b.id) { return f } }
            return nil
        }
        return find(items, nil)
    }

    /// Klasör kendi içine taşınamaz.
    func canMove(_ id: Bookmark.ID, to target: BookmarkTarget) -> Bool {
        guard let moving = item(id) else { return false }
        guard let parent = target.parent else { return true }
        func holds(_ b: Bookmark) -> Bool { b.id == parent || (b.children ?? []).contains(where: holds) }
        return !holds(moving) && item(parent)?.isFolder == true
    }

    /// `target.index` öğe yerinden alınmadan önceki sıradır.
    @discardableResult
    func move(_ id: Bookmark.ID, to target: BookmarkTarget) -> Bool {
        guard canMove(id, to: target), let moving = item(id), let old = location(of: id) else { return false }
        var list = Self.prune(items) { $0.id == id }
        let shift = old.parent == target.parent && target.index.map { old.index < $0 } == true ? 1 : 0
        func insert(_ l: inout [Bookmark]) { l.insert(moving, at: min(max((target.index ?? l.count) - shift, 0), l.count)) }
        func walk(_ l: inout [Bookmark]) -> Bool {
            for i in l.indices where l[i].children != nil {
                if l[i].id == target.parent { insert(&l[i].children!); return true }
                if walk(&l[i].children!) { return true }
            }
            return false
        }
        if target.parent == nil { insert(&list) } else if !walk(&list) { return false }
        if list != items { items = list; save() }
        return true
    }

    /// Listede zaten bulunan adresleri ve böyle boşalan klasörleri çıkarır.
    func new(in list: [Bookmark]) -> [Bookmark] {
        list.compactMap { b in
            guard let children = b.children else { return b.url.map(contains) == true ? nil : b }
            var b = b
            b.children = new(in: children)
            return b.children!.isEmpty ? nil : b
        }
    }

    func contains(_ url: URL) -> Bool { item(for: url) != nil }

    func item(for url: URL) -> Bookmark? {
        func find(_ list: [Bookmark]) -> Bookmark? {
            for b in list { if b.url == url { return b }; if let f = find(b.children ?? []) { return f } }
            return nil
        }
        return find(items)
    }

    func add(_ bookmark: Bookmark, to folder: Bookmark.ID? = nil) {
        if let folder {
            edit(folder) { $0.children?.append(bookmark) }
        } else {
            items.append(bookmark)
            save()
        }
    }

    func rename(_ id: Bookmark.ID, to title: String) { edit(id) { $0.title = title } }

    func setURL(_ id: Bookmark.ID, _ url: URL) { edit(id) { $0.url = url } }

    func setColor(_ id: Bookmark.ID, _ color: FolderColor?) { edit(id) { $0.color = color } }

    func remove(_ id: Bookmark.ID) { removeAll { $0.id == id } }

    func remove(_ ids: Set<Bookmark.ID>) { removeAll { ids.contains($0.id) } }

    func remove(url: URL) { removeAll { $0.url == url } }

    func replaceAll(with new: [Bookmark]) {
        items = new
        save()
    }

    private func removeAll(where match: (Bookmark) -> Bool) {
        items = Self.prune(items, match)
        save()
    }

    private static func prune(_ list: [Bookmark], _ match: (Bookmark) -> Bool) -> [Bookmark] {
        list.filter { !match($0) }.map { b in
            var b = b
            b.children = b.children.map { prune($0, match) }
            return b
        }
    }

    private func edit(_ id: Bookmark.ID, _ change: (inout Bookmark) -> Void) {
        func apply(_ list: inout [Bookmark]) -> Bool {
            for i in list.indices {
                if list[i].id == id { change(&list[i]); return true }
                if list[i].children != nil, apply(&list[i].children!) { return true }
            }
            return false
        }
        if apply(&items) { save() }
    }

    private func save() {
        do { try file?.save(items) } catch {
            onError?("Yer işaretleri kaydedilemedi: \(error.localizedDescription)")
        }
    }
}
