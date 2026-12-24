import WebKit

/// Seçmeyi, kopyalamayı ve sağ tıklamayı engelleyen sitelerde bu engeli kaldırır.
/// Copy olayını kendisi kullanan siteler (belge düzenleyiciler gibi) bozulabileceği için site site açılır.
enum CopyUnlock {
    static func applies(to url: URL?, _ p: Preferences) -> Bool {
        guard ["http", "https", "file"].contains(url?.scheme?.lowercased()) else { return false }
        return p.unlocksCopyEverywhere || (SiteEnvironment.key(url).map(p.copySites.contains) ?? false)
    }

    static func userScript(_ p: Preferences) -> WKUserScript? {
        guard p.unlocksCopyEverywhere || !p.copySites.isEmpty else { return nil }
        let list = (try? JSONEncoder().encode(p.copySites.sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        // Gömülü çerçevelerde karar en üstteki sayfaya göre verilir.
        let start = """
            (() => {
              const up = location.ancestorOrigins;
              let host = ''; try { host = new URL(up.length ? up[up.length - 1] : location.href).host; } catch {}
              if (\(p.unlocksCopyEverywhere) || \(list).includes(host)) woxCopy(true);
            })();
            """
        return WKUserScript(source: script + start, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageWatch.world)
    }

    /// Açık sayfada yenilemeden açar ya da kapatır.
    static func set(_ on: Bool, in webView: WKWebView) {
        guard webView.url != nil else { return }
        let code = on ? "if (!globalThis.woxCopy) { \(script) }\nwoxCopy(true);" : "globalThis.woxCopy?.(false);"
        webView.evaluateJavaScript(code, in: nil, in: PageWatch.world, completionHandler: nil)
    }

    /// Olaylar sayfanın kendi dinleyicilerine ulaşmadan durdurulur; tarayıcının olağan davranışı kalır.
    private static let script = """
        globalThis.woxCopy = (() => {
          let on = false;
          const sheet = new CSSStyleSheet();
          sheet.replaceSync('*, *::before, *::after { -webkit-user-select: text !important; user-select: text !important; } ::selection { background: Highlight !important; color: HighlightText !important; }');
          const stop = e => { if (on) e.stopImmediatePropagation(); };
          for (const t of ['copy', 'cut', 'contextmenu', 'selectstart']) addEventListener(t, stop, true);
          addEventListener('keydown', e => { if ((e.metaKey || e.ctrlKey) && ['a', 'c', 'x'].includes(e.key.toLowerCase())) stop(e); }, true);
          // Seçimi fareye basarken engelleyenler: yalnızca düz yazının üstünde, düğme ve bağlantılara dokunmadan.
          addEventListener('mousedown', e => {
            const t = e.composedPath()[0];
            if (!(t instanceof Element) || t.closest('a, button, input, textarea, select, label, summary, canvas, video, [role], [onclick], [draggable=true], [contenteditable]')) return;
            if (e.button === 2 || [...t.childNodes].some(n => n.nodeType === 3 && n.data.trim())) stop(e);
          }, true);
          return value => {
            on = value;
            const others = document.adoptedStyleSheets.filter(s => s !== sheet);
            document.adoptedStyleSheets = on ? [...others, sheet] : others;
          };
        })();

        """
}
