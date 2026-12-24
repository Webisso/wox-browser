import AppKit
import WebKit

/// Koyu görünümü olmayan sayfaları karartır. Önce sayfadan kendi koyu görünümü istenir;
/// sayfa yine de açık renkliyse renkleri çevrilir, resim ve videolar olduğu gibi kalır.
enum DarkPages {
    static func applies(to url: URL?, _ p: Preferences) -> Bool {
        p.darkPages && ["http", "https", "file"].contains(url?.scheme?.lowercased())
            && !(SiteEnvironment.key(url).map(p.darkExceptions.contains) ?? false)
    }

    static func userScript(_ p: Preferences) -> WKUserScript? {
        guard p.darkPages else { return nil }
        let list = (try? JSONEncoder().encode(p.darkExceptions.sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        // Gömülü çerçevelerde karar en üstteki sayfaya göre verilir.
        let start = """
            (() => {
              const up = location.ancestorOrigins;
              const top = up.length ? up[up.length - 1] : location.href;
              let host = ''; try { host = new URL(top).host; } catch {}
              if (!\(list).includes(host)) woxDark(true);
            })();
            """
        return WKUserScript(source: script + start, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageWatch.world)
    }

    /// Açık sayfayı yenilemeden karartır ya da eski haline getirir.
    static func set(_ on: Bool, in webView: WKWebView) {
        webView.appearance = on ? NSAppearance(named: .darkAqua) : nil
        guard webView.url != nil else { return }
        let code = on ? "if (!globalThis.woxDark) { \(script) }\nwoxDark(true);" : "globalThis.woxDark?.(false);"
        webView.evaluateJavaScript(code, in: nil, in: PageWatch.world, completionHandler: nil)
    }

    private static let script = """
        globalThis.woxDark = (() => {
          const inner = window !== window.top;
          const media = 'img, video, picture > img, canvas, embed, object, svg image, [style*="background-image"]';
          const flip = 'invert(1) hue-rotate(180deg)';
          // İçteki açık renkli çerçeveyi dıştaki sayfa zaten çevirir.
          const light = `${inner ? '' : `html { filter: ${flip} !important; }`} :is(${media}) { filter: ${flip} !important; }
            :is(${media}) :is(${media}) { filter: none !important; } :fullscreen { filter: ${flip} !important; }`;
          const dark = inner ? `html { filter: ${flip} !important; }` : '';
          const sheet = new CSSStyleSheet();
          let on = false, timers = [];

          const luma = color => {
            const m = color.match(/[\\d.]+/g)?.map(Number);
            if (!m || (m.length > 3 && m[3] < 0.5)) return null;
            const k = color.startsWith('color(') ? 1 : 255;
            return (0.2126 * m[0] + 0.7152 * m[1] + 0.0722 * m[2]) / k;
          };
          // Sayfanın birkaç noktasında en üstteki dolu arka plana bakar; filtre bu değerleri değiştirmez.
          const isDark = () => {
            const points = [[.5, .5], [.1, .3], [.9, .3], [.1, .8], [.9, .8], [.5, .15]];
            const root = luma(getComputedStyle(document.documentElement).backgroundColor);
            const body = document.body && luma(getComputedStyle(document.body).backgroundColor);
            const scheme = getComputedStyle(document.documentElement).colorScheme;
            const base = body ?? root ?? (/dark/.test(scheme) ? 0.1 : 1);
            let votes = 0;
            for (const [x, y] of points) {
              const found = document.elementsFromPoint(innerWidth * x, innerHeight * y).map(e => luma(getComputedStyle(e).backgroundColor)).find(l => l !== null);
              if ((found ?? base) < 0.4) votes++;
            }
            return votes > points.length / 2;
          };
          const check = () => {
            if (!on || !document.body) return;
            const css = isDark() ? dark : light;
            if (sheet.wox !== css) { sheet.wox = css; sheet.replaceSync(css); }
          };
          const later = () => { check(); timers.forEach(clearTimeout); timers = [300, 1200, 3000].map(t => setTimeout(check, t)); };
          addEventListener('DOMContentLoaded', check);
          addEventListener('load', later);

          return value => {
            on = value;
            const others = document.adoptedStyleSheets.filter(s => s !== sheet);
            if (!on) { document.adoptedStyleSheets = others; return; }
            // Karar verilene kadar açık renkli sayılır ki sayfa beyaz parlamasın.
            if (document.readyState === 'loading') { sheet.wox = light; sheet.replaceSync(light); } else later();
            document.adoptedStyleSheets = [...others, sheet];
          };
        })();

        """
}
