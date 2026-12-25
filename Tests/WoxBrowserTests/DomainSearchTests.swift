import AppKit
import SwiftUI
import Testing
@testable import WoxBrowser

@Suite struct DomainSearchTests {
    @Test func namesFromText() {
        func s(_ t: String) -> String? { DomainSearch.split(t).map { $0.name + ($0.suffix.map { "|\($0)" } ?? "") } }
        #expect(s("Çiçek Dükkânı") == "cicekdukkani")
        #expect(s("ISPARTA gülü") == "ispartagulu")
        #expect(s("https://www.ornek.com.tr/a?b=1") == "ornek|com.tr")
        #expect(s("ornek.xyz") == "ornek|xyz" && s("my-app") == "my-app" && s("ornek.") == "ornek")
        for bad in ["", "  ", "-a", "a-", "a_b", "a;rm", "\(String(repeating: "a", count: 64))"] { #expect(s(bad) == nil, "\(bad)") }
    }

    @Test func readsAnswers() {
        #expect(DomainSearch.status(code: 404, Data()) == .free)
        #expect(DomainSearch.status(code: 200, Data(#"{"objectClassName":"domain"}"#.utf8)) == .taken)
        #expect(DomainSearch.status(code: 200, Data("<html>".utf8)) == .unknown && DomainSearch.status(code: 429, Data()) == .unknown)
        for free in ["No match found for x.com.tr", "Domain not found.", "The queried object does not exist: DOMAIN NOT FOUND", "Domain Name: x.so\nThe queried object does not exist: No Object Found",
                     "NOT FOUND", "No Data Found", "Domain: x.de\nStatus: free", "Domain: x.eu\nScript: LATIN\n\nStatus: AVAILABLE"] {
            #expect(DomainSearch.status(whois: free) == .free, "\(free)")
        }
        for taken in ["** Domain Name: a.tr\nDomain Status: Active", "Domain: a.de\nNserver: ns1.a.de\nStatus: connect", "Registrar: X", "Domain:\n  a.gg\n\nRegistrant:\n  A"] {
            #expect(DomainSearch.status(whois: taken) == .taken, "\(taken)")
        }
        for odd in ["", "Query rate limit exceeded", "connect: refused"] { #expect(DomainSearch.status(whois: odd) == .unknown, "\(odd)") }
    }

    @Test func asksOnceAndKeepsAnswers() async {
        var asked: [String] = []
        let d = DomainSearch { asked.append($0); return $0 == "ornek.com" ? .taken : $0.hasSuffix(".io") ? .unknown : .free }
        #expect(!d.set("a_b") && d.set("ornek.istanbul"))
        #expect(d.mainDomains.first == "ornek.istanbul")
        await d.run()
        #expect(d.statuses["ornek.com"] == .taken && d.statuses["ornek.istanbul"] == .free && d.statuses["getornek.com"] == .free)
        #expect(Set(asked).count == asked.count)
        asked = []
        await d.run()
        #expect(asked == ["ornek.io"])           // yalnızca cevapsız kalan
        asked = []
        await d.run(again: true)
        #expect(asked.count == d.statuses.count)
        d.set("ornek.com")
        #expect(d.mainDomains.first == "ornek.com" && d.mainDomains.count == DomainSearch.main.count)
    }

    /// Aynı anda çok sayıda komut çalışınca hiçbiri takılmamalı.
    @Test(.timeLimit(.minutes(1))) func manyToolsAtOnce() async throws {
        for _ in 0..<15 {
            let done = await withTaskGroup(of: String?.self) { g in
                for i in 0..<20 { g.addTask { try? await DomainLookup.run("printf", ["\(i)"]) } }
                var all: Set<String> = []
                for await s in g { if let s { all.insert(s) } }
                return all
            }
            #expect(done.count == 20)
        }
    }

    @Test func pageAddresses() {
        #expect(InternalPage.clean(URL(string: "wox://domain/Ornek.com")!)?.absoluteString == "wox://domain/ornek.com")
        #expect(InternalPage.clean(URL(string: "wox://domain")!) == InternalPage.domains.url)
        #expect(DomainSearch.buyURL("a b").absoluteString == "https://instantdomainsearch.com/?q=a%20b")
        let b = Browser()
        b.show(.domains)
        #expect(b.active.internalPage == .domains && b.tabs.count == 1)
    }

    /// `WOX_NET=1`: gerçek servisler. google her yerde dolu, uydurma ad boş olmalı.
    @Test func realServices() async {
        guard ProcessInfo.processInfo.environment["WOX_NET"] != nil else { return }
        for (name, want) in [("google", DomainSearch.Status.taken), ("qzxwvkj83hdp", .free)] {
            let d = DomainSearch()
            d.set(name)
            let time = await ContinuousClock().measure { await d.run() }
            let odd = (d.mainDomains + d.otherDomains).filter { d.statuses[$0] != want }.map { "\($0)=\(d.statuses[$0]!)" }
            print("GERCEK \(name) \(time) beklenmeyen: \(odd)")
        }
    }

    @Test func snapshot() async throws {
        guard let out = ProcessInfo.processInfo.environment["WOX_SNAP"] else { return }
        let b = Browser(), tab = b.active
        tab.load(InternalPage.searchURL("woxtarayici"))
        let host = NSHostingView(rootView: InternalPageView(page: .domains, tab: tab).environment(b).frame(width: 1150, height: 900))
        host.frame = NSRect(x: 0, y: 0, width: 1150, height: 900)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = host
        try await Task.sleep(for: .seconds(9))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: out).appending(path: "domain.png"))
        win.close()
    }
}
