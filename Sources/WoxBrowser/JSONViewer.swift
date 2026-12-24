import WebKit

/// Ham JSON sayfasını renkli, katlanabilir ve aranabilir bir ağaca çevirir.
enum JSONViewer {
    static func isJSON(_ mime: String?) -> Bool {
        guard let m = mime?.lowercased() else { return false }
        return m == "application/json" || m == "text/json" || m.hasSuffix("+json")
    }

    /// Başarılıysa true. Bozuk JSON'da sayfa olduğu gibi kalır.
    @discardableResult
    static func show(in webView: WKWebView) async -> Bool {
        (try? await webView.callAsyncJavaScript(script, contentWorld: PageWatch.world)) as? Bool ?? false
    }

    private static let script = #"""
    let raw = document.body?.textContent ?? '';
    // Sunucu kodlamayı bildirmezse WebKit metni Latin-1 sanır; JSON ise her zaman UTF-8'dir.
    if (document.characterSet === 'windows-1252' && raw.length <= 30_000_000 && /[^\x00-\x7f]/.test(raw)) {
      const table = new Map([...new TextDecoder('windows-1252').decode(Uint8Array.from({ length: 256 }, (_, i) => i))].map((c, i) => [c.charCodeAt(0), i]));
      const bytes = new Uint8Array(raw.length);
      let ok = true;
      for (let i = 0; i < raw.length && ok; i++) { const b = table.get(raw.charCodeAt(i)); ok = b !== undefined; bytes[i] = b; }
      if (ok) try { raw = new TextDecoder('utf-8', { fatal: true }).decode(bytes); } catch {}
    }
    if (!raw || raw.length > 30_000_000 || document.getElementById('wox-json')) return false;
    // JavaScript büyük sayıları yuvarlar; sayının kaynaktaki yazılışını saklıyoruz.
    class Num { constructor(s) { this.s = s; } }
    let data;
    try { data = JSON.parse(raw, (k, v, c) => typeof v === 'number' ? new Num(c?.source ?? String(v)) : v); } catch { return false; }

    const sheet = new CSSStyleSheet();
    sheet.replaceSync(`
      :root { color-scheme: light dark; --k:#8b2252; --s:#1a7f37; --n:#0550ae; --b:#cf222e; --m:#8c8c8c; --bg:#fff; --bar:#f4f4f5; --hit:#fff3b0; --fg:#222 }
      @media (prefers-color-scheme: dark) { :root { --k:#d2a8ff; --s:#7ee787; --n:#79c0ff; --b:#ff9b8e; --m:#7d8590; --bg:#1b1c1e; --bar:#26272a; --hit:#5b4a00; --fg:#e6e6e6 } }
      body { margin:0; background:var(--bg); color:var(--fg); font:12.5px/1.6 ui-monospace,Menlo,monospace }
      #bar { position:sticky; top:0; display:flex; gap:8px; align-items:center; padding:8px 12px; background:var(--bar); font-family:system-ui; z-index:1 }
      #bar input { flex:1; max-width:360px; padding:4px 9px; border-radius:6px; border:1px solid var(--m); background:var(--bg); color:inherit; font:inherit }
      #bar button { padding:4px 10px; border-radius:6px; border:1px solid var(--m); background:var(--bg); color:inherit; font:inherit }
      #bar span { color:var(--m) }
      #tree, #hits, #raw { padding:10px 14px } #raw { white-space:pre-wrap; word-break:break-word; margin:0 }
      .c { padding-left:20px } .r { word-break:break-word } .t { cursor:pointer; user-select:none; display:inline-block; width:14px; margin-left:-14px; color:var(--m) }
      .c, #tree { margin-left:2px } #tree { padding-left:26px }
      .k { color:var(--k) } .s { color:var(--s) } .n { color:var(--n) } .b { color:var(--b) } .m { color:var(--m) } a { color:inherit }
      .hit { padding:2px 6px; border-radius:5px; cursor:pointer } .hit:hover, .on { background:var(--hit) } [hidden] { display:none !important }`);
    document.adoptedStyleSheets = [sheet];

    const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; };
    const isBox = v => v !== null && typeof v === 'object' && !(v instanceof Num);
    const leaf = v => {
      if (v instanceof Num) return el('span', 'n', v.s);
      if (typeof v !== 'string') return el('span', 'b', String(v));
      const s = el('span', 's', JSON.stringify(v));
      if (/^https?:\/\/\S+$/.test(v)) { const a = el('a'); a.href = v; a.append(s); return a; }
      return s;
    };
    const label = v => Array.isArray(v) ? `[${v.length}]` : `{${Object.keys(v).length}}`;
    const PAGE = 200;

    function row(key, value, isIndex) {
      const box = el('div'), line = el('div', 'r');
      box.append(line);
      if (key !== null) line.append(el('span', isIndex ? 'm' : 'k', isIndex ? key : JSON.stringify(key)), el('span', 'm', ': '));
      if (!isBox(value)) { line.append(leaf(value)); return box; }
      const keys = Array.isArray(value) ? null : Object.keys(value), count = keys ? keys.length : value.length;
      const toggle = el('span', 't', '▸'), kids = el('div', 'c');
      line.prepend(toggle); line.append(el('span', 'm', label(value))); kids.hidden = true; box.append(kids);
      let shown = 0;
      // Çocuklar açılınca ve parça parça oluşturulur; büyük dosyalar takılmaz.
      const more = until => {
        kids.querySelector(':scope > button')?.remove();
        for (; shown < Math.min(count, until); shown++) {
          const k = keys ? keys[shown] : shown;
          const r = row(String(k), value[k], !keys); r.dataset.k = k; kids.append(r);
        }
        if (shown < count) { const b = el('button', '', `${count - shown} öğe daha`); b.onclick = () => more(shown + PAGE); kids.append(b); }
      };
      box.open = (on, index = 0) => { if (on && shown <= index) more(Math.max(shown + PAGE, index + 1)); kids.hidden = !on; toggle.textContent = on ? '▾' : '▸'; };
      box.child = k => { box.open(true, keys ? keys.indexOf(k) : Number(k)); return [...kids.children].find(c => c.dataset.k === String(k)); };
      box.isOpen = () => !kids.hidden;
      line.addEventListener('click', e => { if (e.target.closest('a') || getSelection().toString()) return; box.open(kids.hidden); });
      return box;
    }

    const bar = el('div'), search = el('input'), info = el('span'), tree = el('div'), hits = el('div'), rawView = el('pre');
    bar.id = 'bar'; tree.id = 'tree'; hits.id = 'hits'; rawView.id = 'raw'; hits.hidden = rawView.hidden = true;
    search.placeholder = 'Anahtar veya değer ara'; search.id = 'wox-json';
    const button = (t, f) => { const b = el('button', '', t); b.onclick = () => f(b); return b; };
    const root = row(null, data, false); tree.append(root);
    const visit = (box, depth) => { if (!box.open) return; box.open(depth > 0); if (depth > 1) for (const c of box.lastChild.children) visit(c, depth - 1); };
    visit(root, 2);
    bar.append(search, button('Aç', () => visit(root, 6)), button('Kapat', () => visit(root, 1)),
      button('Ham', b => { const on = rawView.hidden; if (on && !rawView.textContent) rawView.textContent = raw; rawView.hidden = !on; tree.hidden = on; hits.hidden = true; b.textContent = on ? 'Ağaç' : 'Ham'; }), info);

    const name = p => p.reduce((s, k) => typeof k === 'number' ? `${s}[${k}]` : /^[\p{L}_$][\p{L}\p{N}_$]*$/u.test(k) ? (s ? `${s}.${k}` : k) : `${s}[${JSON.stringify(k)}]`, '');
    const reveal = path => {
      search.value = ''; hits.hidden = true; tree.hidden = false; info.textContent = name(path);
      let b = root; for (const k of path) b = b.child(k);
      document.querySelectorAll('.on').forEach(e => e.classList.remove('on'));
      b.firstChild.classList.add('on'); b.scrollIntoView({ block: 'center' });
    };
    let timer;
    search.oninput = () => { clearTimeout(timer); timer = setTimeout(() => {
      const q = search.value.toLowerCase(); hits.replaceChildren(); rawView.hidden = true;
      hits.hidden = !q; tree.hidden = !!q; info.textContent = '';
      if (!q) return;
      let n = 0; const stack = [[data, []]];
      while (stack.length && n < 500) {
        const [v, path] = stack.pop(), key = path.at(-1);
        const text = isBox(v) ? '' : v instanceof Num ? v.s : String(v);
        if (path.length && ((typeof key === 'string' && key.toLowerCase().includes(q)) || text.toLowerCase().includes(q))) {
          const h = el('div', 'hit'); h.append(el('span', 'k', name(path)), el('span', 'm', ': '), isBox(v) ? el('span', 'm', label(v)) : el('span', '', text.slice(0, 200)));
          h.onclick = () => reveal(path); hits.append(h); n++;
        }
        if (isBox(v)) { const ks = Array.isArray(v) ? [...v.keys()] : Object.keys(v); for (let i = ks.length - 1; i >= 0; i--) stack.push([v[ks[i]], [...path, ks[i]]]); }
      }
      info.textContent = n === 500 ? '500+ sonuç' : `${n} sonuç`;
    }, 120); };

    document.body.replaceChildren(bar, tree, hits, rawView);
    return true;
    """#
}
