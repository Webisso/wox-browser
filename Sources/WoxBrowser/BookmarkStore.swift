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

    static func link(_ title: String, _ url: URL) -> Bookmark { Bookmark(title: title, url: url) }
    static func folder(_ title: String, _ children: [Bookmark] = []) -> Bookmark { Bookmark(title: title, children: children) }
}

@Observable
final class BookmarkStore {
    private(set) var items: [Bookmark]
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

    func contains(_ url: URL) -> Bool {
        func any(_ list: [Bookmark]) -> Bool { list.contains { $0.url == url || any($0.children ?? []) } }
        return any(items)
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

    func remove(url: URL) { removeAll { $0.url == url } }

    func replaceAll(with new: [Bookmark]) {
        items = new
        save()
    }

    private func removeAll(where match: (Bookmark) -> Bool) {
        func prune(_ list: [Bookmark]) -> [Bookmark] {
            list.filter { !match($0) }.map { b in
                var b = b
                b.children = b.children.map(prune)
                return b
            }
        }
        items = prune(items)
        save()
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
