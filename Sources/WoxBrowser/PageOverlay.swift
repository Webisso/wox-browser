import WebKit

/// Sayfanın üzerine geçici bir katman açan araçlar: öğe seçme, yazı tipi bilgisi, cetvel. Esc kapatır.
enum PageOverlay {
    enum Mode: String { case pick, font, ruler }

    struct Pick {
        let rect: CGRect
        let scroll: CGPoint
    }

    /// Katman kapanınca döner. Vazgeçilirse ya da sayfa değişirse nil.
    static func text(_ mode: Mode, in webView: WKWebView) async -> String? { await run(mode, in: webView)?["text"] as? String }

    private static func run(_ mode: Mode, in webView: WKWebView) async -> [String: Any]? {
        let r = try? await webView.callAsyncJavaScript(script, arguments: ["mode": mode.rawValue], contentWorld: PageWatch.world)
        return r as? [String: Any]
    }

    static func pick(in webView: WKWebView) async -> Pick? {
        guard let r = await run(.pick, in: webView), let n = r["rect"] as? [Double], n.count == 6 else { return nil }
        return Pick(rect: CGRect(x: n[0], y: n[1], width: n[2], height: n[3]), scroll: CGPoint(x: n[4], y: n[5]))
    }

    static func close(in webView: WKWebView) {
        webView.evaluateJavaScript("globalThis.woxClose?.()", in: nil, in: PageWatch.world, completionHandler: nil)
    }

    private static let script = #"""
    globalThis.woxClose?.();
    return await new Promise(resolve => {
      const host = document.createElement('div');
      host.id = 'wox-overlay';
      host.style.cssText = 'all:initial;position:fixed;inset:0;width:100vw;height:100vh;margin:0;padding:0;border:0;background:none;overflow:hidden;cursor:crosshair;z-index:2147483647';
      host.popover = 'manual';
      const root = host.attachShadow({ mode: 'closed' });
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(`
        * { box-sizing:border-box } div { position:absolute; pointer-events:none }
        .box { outline:2px solid #0a84ff; background:rgba(10,132,255,.12) } .pin { outline:2px solid #ff453a; background:rgba(255,69,58,.12) }
        .pad { background:rgba(48,209,88,.28) } .mar { background:rgba(255,159,10,.28) }
        .tip { background:#1c1c1e; color:#fff; font:12px/1.5 -apple-system,system-ui; padding:6px 10px; border-radius:8px; white-space:pre; max-width:90vw; box-shadow:0 4px 14px rgba(0,0,0,.35) }
        .line { background:#ff453a } .num { background:#ff453a; color:#fff; font:600 11px/16px -apple-system,system-ui; padding:0 5px; border-radius:4px; transform:translate(-50%,-50%) }
        .help { left:50%; bottom:16px; transform:translateX(-50%); background:#1c1c1e; color:#fff; font:12px/1.5 -apple-system,system-ui; padding:6px 14px; border-radius:99px; white-space:nowrap }`);
      root.adoptedStyleSheets = [sheet];
      document.documentElement.append(host);
      try { host.showPopover(); } catch {}
      const layer = document.createElement('div'), help = document.createElement('div');
      help.className = 'help';
      help.textContent = { pick: 'Görüntüsünü almak için bir öğeye tıkla · Esc: vazgeç', font: 'Yazının üzerine gel, bilgiyi kopyalamak için tıkla · Esc: kapat',
                           ruler: 'Ölçmek için üzerine gel, mesafe için bir öğeye tıkla · Esc: kapat' }[mode];
      root.append(layer, help);

      const add = (cls, x, y, w, h, text) => {
        const d = document.createElement('div'); d.className = cls; d.style.left = x + 'px'; d.style.top = y + 'px';
        if (w !== undefined) { d.style.width = Math.max(0, w) + 'px'; d.style.height = Math.max(0, h) + 'px'; }
        if (text !== undefined) d.textContent = text;
        layer.append(d); return d;
      };
      const n = v => String(Math.round(v * 10) / 10);
      const under = (x, y) => {
        host.style.pointerEvents = 'none';
        let e = document.elementFromPoint(x, y);
        while (e?.shadowRoot) { const inner = e.shadowRoot.elementFromPoint(x, y); if (!inner || inner === e) break; e = inner; }
        host.style.pointerEvents = 'auto';
        return e === host ? null : e;
      };
      const hex = c => { const m = c.match(/[\d.]+/g)?.map(Number); return c.startsWith('rgb') && m ? '#' + m.slice(0, 3).map(v => Math.round(v).toString(16).padStart(2, '0')).join('').toUpperCase() + (m.length > 3 ? ` %${Math.round(m[3] * 100)}` : '') : c; };
      const fontOf = e => { const s = getComputedStyle(e); return { family: s.fontFamily, text:
        `${s.fontFamily.split(',')[0].replace(/["']/g, '').trim()}\nBoyut: ${s.fontSize}  Satır: ${s.lineHeight}\nKalınlık: ${s.fontWeight}${s.fontStyle === 'normal' ? '' : '  ' + s.fontStyle}  Harf arası: ${s.letterSpacing}\nRenk: ${hex(s.color)}` }; };
      const tip = (r, text) => {
        const t = add('tip', 0, 0, undefined, undefined, text), b = t.getBoundingClientRect();
        t.style.left = Math.max(6, Math.min(r.left, innerWidth - b.width - 6)) + 'px';
        t.style.top = (r.bottom + b.height + 8 < innerHeight ? r.bottom + 8 : Math.max(6, r.top - b.height - 8)) + 'px';
      };
      const name = e => e.tagName.toLowerCase() + (e.id ? '#' + e.id : '') + [...e.classList].slice(0, 2).map(c => '.' + c).join('');

      let current = null, pinned = null;
      const line = (x1, y1, x2, y2) => {
        const horizontal = y1 === y2, length = Math.abs(horizontal ? x2 - x1 : y2 - y1);
        if (length < 0.5) return;
        add('line', Math.min(x1, x2), Math.min(y1, y2), horizontal ? length : 1, horizontal ? 1 : length);
        add('num', (x1 + x2) / 2, (y1 + y2) / 2, undefined, undefined, n(length));
      };
      const distances = (a, b) => {
        // İç içe olanlarda dört kenar, ayrı olanlarda aradaki boşluk.
        const overlapX = a.left < b.right && b.left < a.right, overlapY = a.top < b.bottom && b.top < a.bottom;
        const x = (Math.max(a.left, b.left) + Math.min(a.right, b.right)) / 2, y = (Math.max(a.top, b.top) + Math.min(a.bottom, b.bottom)) / 2;
        if (overlapX && overlapY) { line(a.left, y, b.left, y); line(a.right, y, b.right, y); line(x, a.top, x, b.top); line(x, a.bottom, x, b.bottom); return; }
        if (!overlapX) a.right <= b.left ? line(a.right, y, b.left, y) : line(b.right, y, a.left, y);
        if (!overlapY) a.bottom <= b.top ? line(x, a.bottom, x, b.top) : line(x, b.bottom, x, a.top);
      };
      const draw = () => {
        layer.replaceChildren();
        if (pinned?.isConnected) { const p = pinned.getBoundingClientRect(); add('pin', p.left, p.top, p.width, p.height); }
        if (!current?.isConnected) return;
        const r = current.getBoundingClientRect();
        if (mode === 'ruler') {
          const s = getComputedStyle(current), v = k => parseFloat(s[k]) || 0;
          const m = [v('marginTop'), v('marginRight'), v('marginBottom'), v('marginLeft')], p = [v('paddingTop'), v('paddingRight'), v('paddingBottom'), v('paddingLeft')];
          add('mar', r.left, r.top - m[0], r.width, m[0]); add('mar', r.left, r.bottom, r.width, m[2]); add('mar', r.left - m[3], r.top, m[3], r.height); add('mar', r.right, r.top, m[1], r.height);
          add('pad', r.left, r.top, r.width, p[0]); add('pad', r.left, r.bottom - p[2], r.width, p[2]); add('pad', r.left, r.top, p[3], r.height); add('pad', r.right - p[1], r.top, p[1], r.height);
          add('box', r.left, r.top, r.width, r.height);
          if (pinned && pinned !== current) distances(pinned.getBoundingClientRect(), r);
          tip(r, `${name(current)}\n${n(r.width)} × ${n(r.height)}` + (m.some(Boolean) ? `\nDış boşluk: ${m.map(n).join(' ')}` : '') + (p.some(Boolean) ? `\nİç boşluk: ${p.map(n).join(' ')}` : ''));
        } else {
          add('box', r.left, r.top, r.width, r.height);
          tip(r, mode === 'font' ? fontOf(current).text : `${name(current)}  ${n(r.width)} × ${n(r.height)}`);
        }
      };
      const close = async value => {
        removeEventListener('keydown', key, true); removeEventListener('scroll', draw, true); removeEventListener('resize', draw);
        host.remove(); globalThis.woxClose = undefined;
        // Katmansız hali ekrana çizilsin ki görüntüye karışmasın; gizli pencerede kare gelmeyebilir.
        await Promise.race([new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))), new Promise(r => setTimeout(r, 150))]);
        resolve(value);
      };
      const key = e => { if (e.key === 'Escape') { e.preventDefault(); e.stopImmediatePropagation(); close(null); } };
      host.addEventListener('mousemove', e => { const f = under(e.clientX, e.clientY); if (f !== current) { current = f; draw(); } });
      for (const t of ['mousedown', 'mouseup', 'pointerdown', 'pointerup']) host.addEventListener(t, e => { e.preventDefault(); e.stopPropagation(); });
      host.addEventListener('click', e => {
        e.preventDefault(); e.stopPropagation();
        current = under(e.clientX, e.clientY);
        if (!current) return;
        if (mode === 'ruler') { pinned = pinned === current ? null : current; draw(); return; }
        if (mode === 'font') { const f = fontOf(current); close({ text: `${f.text}\n${f.family}` }); return; }
        const r = current.getBoundingClientRect();
        close({ rect: [r.left, r.top, r.width, r.height, scrollX, scrollY] });
      });
      addEventListener('keydown', key, true); addEventListener('scroll', draw, true); addEventListener('resize', draw);
      globalThis.woxClose = () => close(null);
    });
    """#
}
