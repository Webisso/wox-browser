import Foundation
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct BookmarkImportTests {
    // Safari'nin dışa aktarma biçimi.
    let safari = """
    <!DOCTYPE NETSCAPE-Bookmark-file-1>
    \t<HTML>
    \t<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
    \t<Title>Bookmarks</Title>
    \t<H1>Bookmarks</H1>
    \t<DT><H3 FOLDED>Favoriler</H3>
    \t<DL><p>
    \t\t<DT><A HREF="https://example.com/?a=1&amp;b=2">Şans &amp; &#39;Kısmet&#39; &lt;1&gt;</A>
    \t\t<DT><H3 FOLDED>İş</H3>
    \t\t<DL><p>
    \t\t\t<DT><A HREF="https://example.com/x">X</A>
    \t\t\t<DT><H3 FOLDED>Alt</H3>
    \t\t\t<DL><p>
    \t\t\t\t<DT><A HREF="https://example.com/y"></A>
    \t\t\t</DL><p>
    \t\t</DL><p>
    \t\t<DT><A HREF="javascript:void(0)">Betik</A>
    \t</DL><p>
    \t<DT><H3 FOLDED>Yer İşaretleri Menüsü</H3>
    \t<DL><p>
    \t</DL><p>
    \t<DT><H3 FOLDED id="com.apple.ReadingList">Okuma Listesi</H3>
    \t<DL><p>
    \t\t<DT><A HREF="https://example.com/oku">Oku</A>
    \t</DL><p>
    </HTML>
    """

    @Test func safariStructure() {
        let r = BookmarkHTML.parse(safari)
        #expect(r.items.map(\.title) == ["Şans & 'Kısmet' <1>", "İş", "Okuma Listesi"])
        #expect(r.items[0].url?.absoluteString == "https://example.com/?a=1&b=2")
        #expect(r.items[1].children?.map(\.title) == ["X", "Alt"])
        #expect(r.items[1].children?[1].children?.first?.title == "example.com")
        #expect(r.linkCount == 4 && r.skipped == 1)
    }

    @Test func chromeStructure() {
        let r = BookmarkHTML.parse("""
        <H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Çubuk</H3>
            <DL><p><DT><A HREF="https://a.com" ICON="data:image/png;base64,AA>=">A</A></DL><p>
            <DT><A HREF="https://b.com">B</A>
        </DL><p>
        """)
        // Dıştaki başlıksız <DL> bir düzey ekler; çubuk klasörü yine de açılmalı.
        #expect(r.items.map(\.title) == ["A", "B"])
    }

    @Test func nestedFolderNamedFavoritesIsKept() {
        let r = BookmarkHTML.parse(#"<H3>Müzik</H3><DL><H3>Favoriler</H3><DL><A HREF="https://a.com">A</A></DL></DL>"#)
        #expect(r.items[0].children?[0].title == "Favoriler")
    }

    @Test func brokenInput() {
        #expect(BookmarkHTML.parse("").items.isEmpty)
        #expect(BookmarkHTML.parse("merhaba < dünya").items.isEmpty)
        #expect(BookmarkHTML.parse(#"</DL></DL><H3>K</H3><DL><A HREF="https://a.com">A"#).linkCount == 1)
    }

    @Test func largeFileIsFast() {
        let row = #"<DT><A HREF="https://example.com/sayfa">Başlık</A>"# + "\n"
        let html = "<DT><H3>K</H3><DL><p>" + String(repeating: row, count: 5000) + "</DL>"
        let t = ContinuousClock().measure { #expect(BookmarkHTML.parse(html).linkCount == 5000) }
        #expect(t < .seconds(5))
    }
}
