import AppKit
import SwiftUI
import Testing
import WebKit
@testable import WoxBrowser

/// macOS'un sürükleme sırasında pencereye verdiği bilgilerin yerine geçer.
private final class FakeDrag: NSObject, NSDraggingInfo {
    let window: NSWindow
    var draggingLocation: NSPoint = .zero
    let draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("wox-test-\(UUID().uuidString)"))
    let draggingSequenceNumber = Int.random(in: 1000...1_000_000)

    init(_ window: NSWindow, _ id: Bookmark.ID) {
        self.window = window
        draggingPasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(Data(id.uuidString.utf8), forType: NSPasteboard.PasteboardType(BookmarkDrag.type.identifier))
        draggingPasteboard.writeObjects([item])
    }

    /// Finder'dan sürüklenen dosyalar.
    init(_ window: NSWindow, files: [URL]) {
        self.window = window
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files as [NSURL])
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.move, .copy, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

@Suite(.timeLimit(.minutes(1)), .serialized) struct DropTests {
    /// `point` sol üstten ölçülür. Öğeler yerine kayarken beklenir; çizgi beklenen yerde görününce bırakılır.
    private func drop(_ id: Bookmark.ID, of store: BookmarkStore, at point: CGPoint, in window: NSWindow, expecting: BookmarkTarget) async throws {
        let root = window.contentView!, info = FakeDrag(window, id)
        defer { info.draggingPasteboard.releaseGlobally() }
        BookmarkDrag.current = (ObjectIdentifier(store), id)
        func targets(_ v: NSView) -> [NSView] { v.subviews.reversed().flatMap(targets) + (v.registeredDraggedTypes.isEmpty ? [] : [v]) }
        var over: NSView?
        try await eventually("çizgi \(expecting) yerinde görünmeli") {
            over?.draggingExited(info)
            // Liste uzayınca pencere de büyür; nokta her seferinde yeniden hesaplanır.
            info.draggingLocation = root.convert(NSPoint(x: point.x, y: root.isFlipped ? point.y : root.bounds.height - point.y), to: nil)
            over = targets(root).first { $0.bounds.contains($0.convert(info.draggingLocation, from: nil)) && $0.draggingEntered(info) != [] }
            return over?.draggingUpdated(info) == .move && store.dropTarget == expecting
        }
        let view = try #require(over)
        #expect(view.prepareForDragOperation(info) && view.performDragOperation(info))
        view.concludeDragOperation(info)
        try await eventually("bırakıldı") { BookmarkDrag.current == nil && store.dropTarget == nil }
        window.layoutIfNeeded()
    }

    private func link(_ name: String) -> Bookmark { .link(name, URL(string: "https://\(name).example/")!) }

    @Test func barAndCards() async throws {
        let b = Browser(), s = b.bookmarks
        let one = link("bir"), two = link("iki"), folder = Bookmark.folder("Klasör", [link("ic")]), three = link("uc")
        for i in [one, two, folder, three] { s.add(i) }
        let w = host(b); defer { w.close() }
        try await Task.sleep(for: .milliseconds(300))
        func names() -> [String] { s.items.map(\.title) }
        func center(_ item: Bookmark, _ part: CGFloat) -> CGPoint {
            var x: CGFloat = 8
            for i in s.items { let width = BookmarkBar.width(of: i); if i.id == item.id { return CGPoint(x: x + width * part, y: 93) }; x += width + BookmarkBar.spacing }
            return .zero
        }
        try await drop(one.id, of: s, at: center(three, 0.9), in: w, expecting: BookmarkTarget(index: 4))
        #expect(names() == ["iki", "Klasör", "uc", "bir"] && s.dropTarget == nil)
        try await drop(two.id, of: s, at: center(folder, 0.5), in: w, expecting: BookmarkTarget(parent: folder.id))
        #expect(names() == ["Klasör", "uc", "bir"] && s.item(folder.id)?.children?.map(\.title) == ["ic", "iki"])
        // Klasörden çubuğun boş yerine
        try await drop(two.id, of: s, at: CGPoint(x: 800, y: 93), in: w, expecting: BookmarkTarget(index: 3))
        #expect(names() == ["Klasör", "uc", "bir", "iki"])
    }

    @Test func folderList() async throws {
        let b = Browser(), s = b.bookmarks, a = link("a"), c = link("c"), d = link("d"), inner = Bookmark.folder("Alt")
        let folder = Bookmark.folder("Klasör", [a, c, inner]); s.add(folder); s.add(d)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 290, height: 116), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; defer { w.close() }
        w.contentView = NSHostingView(rootView: FolderList(folder: folder.id) {}.environment(b))
        try await Task.sleep(for: .milliseconds(300))
        func row(_ i: CGFloat, _ part: CGFloat) -> CGPoint { CGPoint(x: 100, y: 6 + 32 * (i + part)) }
        try await drop(a.id, of: s, at: row(1, 0.8), in: w, expecting: BookmarkTarget(parent: folder.id, index: 2))
        #expect(s.item(folder.id)?.children?.map(\.title) == ["c", "a", "Alt"])
        try await drop(d.id, of: s, at: row(0, 0.2), in: w, expecting: BookmarkTarget(parent: folder.id, index: 0))
        #expect(s.items.count == 1 && s.item(folder.id)?.children?.map(\.title) == ["d", "c", "a", "Alt"])
        try await drop(c.id, of: s, at: row(3, 0.5), in: w, expecting: BookmarkTarget(parent: inner.id))
        #expect(s.location(of: c.id)?.parent == inner.id)
    }

    /// Ayarlar'daki liste.
    @Test func settingsList() async throws {
        let m = ProfileManager(root: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)"))
        let s = m.browser(for: Profile.firstID).bookmarks, a = link("a"), c = link("c"), folder = Bookmark.folder("Klasör")
        for i in [a, c, folder] { s.add(i) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; defer { w.close() }
        w.contentView = NSHostingView(rootView: BookmarkList(store: s) { _ in }.environment(m.browser(for: Profile.firstID)))
        try await Task.sleep(for: .milliseconds(400))
        let table = try #require(find(NSTableView.self, in: w.contentView))
        func row(_ i: Int, _ part: CGFloat) -> CGPoint {
            let r = table.convert(table.rect(ofRow: i), to: w.contentView)
            return CGPoint(x: 150, y: r.midY + (part - 0.5) * 20)
        }
        try await drop(a.id, of: s, at: row(1, 0.9), in: w, expecting: BookmarkTarget(index: 2))
        #expect(s.items.map(\.title) == ["c", "a", "Klasör"])
        try await drop(c.id, of: s, at: row(2, 0.5), in: w, expecting: BookmarkTarget(parent: folder.id))
        #expect(s.items.map(\.title) == ["a", "Klasör"] && s.location(of: c.id)?.parent == folder.id)
    }

    /// Şeride bırakılan dosyalar sırayla yeni sekmelerde açılır; sayfa yerinde kalır.
    @Test func filesOnTabStrip() async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.yaml": "b", "c.zip": "c"])
        let b = Browser(); b.active.load(site["a.html"])
        let w = host(b); defer { w.close() }
        try await eventually("A") { b.active.title == "A" }
        let root = w.contentView!, info = FakeDrag(w, files: [site["b.yaml"], site["c.zip"]])
        defer { info.draggingPasteboard.releaseGlobally() }
        // Hem sekmenin hem şeridin boş yerinin üstü
        for x in [150.0, 700.0] {
            info.draggingLocation = root.convert(NSPoint(x: x, y: root.isFlipped ? 19 : root.bounds.height - 19), to: nil)
            func targets(_ v: NSView) -> [NSView] { v.subviews.reversed().flatMap(targets) + (v.registeredDraggedTypes.isEmpty ? [] : [v]) }
            var over: NSView?
            try await eventually("şerit dosyayı kabul etmeli") {
                over = targets(root).first { !($0 is WKWebView) && $0.bounds.contains($0.convert(info.draggingLocation, from: nil)) && $0.draggingEntered(info) != [] }
                return over != nil
            }
            let view = try #require(over)
            #expect(view.prepareForDragOperation(info) && view.performDragOperation(info))
            view.concludeDragOperation(info)
            try await eventually("açıldı") { b.active.url?.lastPathComponent == "c.zip" }
            #expect(b.tabs.map(\.displayTitle) == ["A", "b.yaml", "c.zip"])
            b.close(b.tabs[2]); b.close(b.tabs[1])
        }
    }
}
