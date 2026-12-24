import AppKit
import WebKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct SleepTests {
    let site: Site
    init() throws {
        site = try Site([
            "bos.html": "<title>Boş</title>",
            "form.html": """
              <title>Form</title><input id=a value=ilk><textarea id=t></textarea>
              <div id=c contenteditable>yazı</div>
              """,
            "dis.html": "<title>Dış</title><iframe id=f src=form.html></iframe>",
            "ses.html": """
              <title>Ses</title><script>
              function cal(){ const c=new AudioContext(); const o=c.createOscillator(); const g=c.createGain();
                g.gain.value=0.002; o.connect(g); g.connect(c.destination); o.start(); window.ctx=c; return c.resume().then(()=>c.state) }
              function calDosya(){ const n=8000*20, b=new DataView(new ArrayBuffer(44+n*2)); const s=(o,t)=>[...t].forEach((c,i)=>b.setUint8(o+i,c.charCodeAt(0)));
                s(0,'RIFF');b.setUint32(4,36+n*2,true);s(8,'WAVEfmt ');b.setUint32(16,16,true);b.setUint16(20,1,true);b.setUint16(22,1,true);
                b.setUint32(24,8000,true);b.setUint32(28,16000,true);b.setUint16(32,2,true);b.setUint16(34,16,true);s(36,'data');b.setUint32(40,n*2,true);
                for(let i=0;i<n;i++)b.setInt16(44+i*2,Math.sin(i/4)*60,true);
                window.au=new Audio(URL.createObjectURL(new Blob([b],{type:'audio/wav'}))); au.play() }
              </script>
              """,
        ])
    }

    /// Sayfayı açar, arka plana atar.
    private func background(_ name: String, in b: Browser, title: String) async throws -> Tab {
        let t = b.newTab(url: site[name])
        try await eventually("\(title) yüklendi") { t.title == title && !t.isLoading }
        return t
    }

    /// execCommand gerçek (isTrusted) klavye girişi gibi olay üretir.
    private func type(_ text: String, into id: String, _ t: Tab, doc: String = "document") async throws {
        _ = try await t.webView!.evaluateJavaScript("""
          (()=>{const d=\(doc);const e=d.getElementById('\(id)');e.focus();
          if(e.select)e.select();else d.getSelection().selectAllChildren(e);
          return d.execCommand(\(text.isEmpty ? "'delete'" : "'insertText',false,'\(text)'"))})()
          """)
        try await Task.sleep(for: .milliseconds(80))
    }

    @Test func idleTabSleepsAndWakes() async throws {
        let b = Browser(); let first = b.active; let w = host(b); defer { w.close() }
        let t = try await background("bos.html", in: b, title: "Boş")
        weak let old = t.webView
        b.select(first)
        b.sleepIdleTabs(after: 60)                     // süre dolmadı
        try await Task.sleep(for: .milliseconds(200))
        #expect(t.webView != nil)
        t.lastUsed = .now - 61
        b.sleepIdleTabs(after: 60)
        try await eventually("uyudu ve bellekten çıktı") { t.webView == nil && old == nil }
        #expect(t.displayTitle == "Boş" && t.url == site["bos.html"])
        b.select(t)
        try await eventually("uyandı") { t.webView?.title == "Boş" && !t.isLoading }
    }

    @Test func activeTabNeverSleeps() async throws {
        let b = Browser(); let t = try await background("bos.html", in: b, title: "Boş")
        t.lastUsed = .distantPast
        b.sleepIdleTabs(after: 60)
        await t.sleepIfIdle()
        #expect(t.webView != nil)
    }

    @Test(arguments: ["a", "t", "c"]) func filledFormStaysAwake(field: String) async throws {
        let b = Browser(); let first = b.active; let w = host(b); defer { w.close() }
        let t = try await background("form.html", in: b, title: "Form")
        try await type("merhaba", into: field, t)
        b.select(first)
        await t.sleepIfIdle()
        #expect(t.webView != nil)
        // Eski haline dönünce uyuyabilir.
        try await type(["a": "ilk", "t": "", "c": "yazı"][field]!, into: field, t)
        await t.sleepIfIdle()
        #expect(t.webView == nil)
    }

    @Test func formInsideIframeStaysAwake() async throws {
        let b = Browser(); let first = b.active; let w = host(b); defer { w.close() }
        let t = try await background("dis.html", in: b, title: "Dış")
        // file:// çerçeveleri birbirine erişemediği için yazıyı çerçevenin kendisinde yapıyoruz.
        t.webView!.configuration.userContentController.add(Grab.shared, name: "grab")
        t.webView!.configuration.userContentController.addUserScript(WKUserScript(
            source: "if (self !== top) webkit.messageHandlers.grab.postMessage(1)", injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        t.reload()
        try await eventually("çerçeve bulundu") { Grab.shared.frame != nil }
        _ = try await t.webView!.callAsyncJavaScript(
            "const e=document.getElementById('a');e.focus();e.select();return document.execCommand('insertText',false,'x')",
            in: Grab.shared.frame, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(150))
        b.select(first)
        await t.sleepIfIdle()
        #expect(t.webView != nil)
        try await eventually("sayfa yenilendi") { t.webView?.reload(); try await Task.sleep(for: .milliseconds(300)); return !t.isLoading }
        await t.sleepIfIdle()
        #expect(t.webView == nil)
    }

    /// Hem Web Audio hem normal <audio> ile.
    @Test(arguments: [("cal(); 0", "ctx.close(); 0"), ("calDosya(); 0", "au.pause(); 0")])
    func soundKeepsAwake(start: String, stop: String) async throws {
        let b = Browser(); let first = b.active; let w = host(b); defer { w.close() }
        let t = try await background("ses.html", in: b, title: "Ses")
        let page = try #require(t.webView)
        // evaluateJavaScript kullanıcı hareketi sayılır; sesin başlaması için gerekli.
        _ = try await page.evaluateJavaScript(start)
        try await eventually("WebKit sesi bildirdi") { Tab.isPlayingAudio(page) }
        b.select(first)
        try await Task.sleep(for: .milliseconds(300))
        await t.sleepIfIdle()
        #expect(t.webView != nil)
        _ = try await page.evaluateJavaScript(stop)
        try await eventually("ses bitti") { !Tab.isPlayingAudio(page) }
        await t.sleepIfIdle()
        #expect(t.webView == nil)
    }

    private final class Grab: NSObject, WKScriptMessageHandler {
        static let shared = Grab()
        var frame: WKFrameInfo?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { frame = m.frameInfo }
    }
}
