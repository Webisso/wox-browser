import Foundation
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct SessionTests {
    let site: Site
    let file: JSONFile<Session>
    init() throws {
        site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>", "c.html": "<title>C</title>"])
        file = JSONFile(url: site["veri/oturum.json"])
    }

    @Test func restoresTabsLazily() async throws {
        let b = Browser(sessionFile: file)
        b.active.load(site["a.html"])
        let t2 = b.newTab(url: site["b.html"]); b.newTab(url: site["c.html"])
        b.select(t2)
        try await eventually("yüklendi") { b.tabs.map(\.title) == ["A", "B", "C"] }
        b.saveSession()

        let r = Browser(sessionFile: file)
        #expect(r.session == b.session)
        #expect(r.tabs.map { $0.webView != nil } == [false, true, false])
        try await eventually("seçili yüklendi") { r.active.title == "B" && !r.active.isLoading }
        r.select(r.tabs[2])
        #expect(r.tabs[2].webView != nil && r.tabs[2].displayTitle == "C")
    }

    @Test func savesByItself() async throws {
        let b = Browser(sessionFile: file)
        b.newTab(url: site["a.html"])
        try await eventually("kendiliğinden yazıldı") { file.load()?.tabs.last?.title == "A" }
    }

    @Test func corruptFileIsKeptAside() throws {
        try FileManager.default.createDirectory(at: site["veri"], withIntermediateDirectories: true)
        try Data("{bozuk".utf8).write(to: file.url)
        let b = Browser(sessionFile: file)
        #expect(b.tabs.count == 1 && b.active.url == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: site["veri"].path())
        #expect(names.contains { $0.contains("bozuk") })
    }
}
