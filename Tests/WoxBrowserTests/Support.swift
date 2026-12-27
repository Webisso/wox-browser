import AppKit
import Network
import SwiftUI
import Testing
@testable import WoxBrowser

/// Koşul sağlanana kadar bekler; süre dolarsa testi düşürür.
func eventually(_ what: Comment, timeout: Duration = .seconds(10), _ condition: () async throws -> Bool,
                sourceLocation: SourceLocation = #_sourceLocation) async throws {
    // GitHub'daki sunucular çok daha yavaş.
    let end = ContinuousClock.now + (ProcessInfo.processInfo.environment["CI"] == nil ? timeout : max(timeout, .seconds(40)))
    while ContinuousClock.now < end {
        if try await condition() { return }
        try await Task.sleep(for: .milliseconds(30))
    }
    Issue.record("Zaman aşımı: \(what)", sourceLocation: sourceLocation)
}

/// Geçici klasörde küçük bir test sitesi.
struct Site {
    let root: URL
    init(_ pages: [String: String]) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, html) in pages {
            try Data("<meta charset=utf-8>\(html)".utf8).write(to: root.appending(path: name))
        }
    }
    subscript(name: String) -> URL { root.appending(path: name) }
}

/// Bu Mac'te http üzerinden sabit sayfalar veren küçük sunucu.
final class PageServer {
    private let listener: NWListener
    private let pages: [String: String]

    init(_ pages: [String: String]) async throws {
        self.pages = pages
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in
            c.start(queue: .main)
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, _, _ in
                MainActor.assumeIsolated {
                    let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ")[safe: 1].map(String.init) ?? ""
                    let body = Data("<meta charset=utf-8>\(self.pages[path] ?? "")".utf8)
                    let head = "HTTP/1.1 \(self.pages[path] == nil ? 404 : 200) X\r\nContent-Type: text/html\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    c.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
                }
            }
        }
        listener.start(queue: .main)
        try await eventually("sayfa sunucusu") { (self.listener.port?.rawValue ?? 0) != 0 }
    }
    deinit { listener.cancel() }
    subscript(path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }
}

/// Gerçek arayüzü ekranda göstermeden bir pencereye yerleştirir.
func host(_ browser: Browser) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    let manager = ProfileManager(root: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)"))
    w.contentView = NSHostingView(rootView: ContentView(profileID: Profile.firstID).environment(browser).environment(manager))
    w.layoutIfNeeded()
    return w
}

func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
    guard let view else { return nil }
    if let v = view as? T { return v }
    for s in view.subviews { if let v = find(type, in: s) { return v } }
    return nil
}

/// Araç çubuğundaki adres kutusu; yeni sekmedeki arama kutusu da aynı türdendir.
func addressBar(in view: NSView?) -> AddressField.Field? {
    if let f = view as? AddressField.Field, f.accessibilityLabel() == "Adres çubuğu" { return f }
    for s in view?.subviews ?? [] { if let f = addressBar(in: s) { return f } }
    return nil
}
