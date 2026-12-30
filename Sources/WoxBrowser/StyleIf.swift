import WebKit

/// CSS'in `if(style(--ad: değer): …; else: …)` işlevini, WebKit desteklemediği sürece sayfaya ekler.
/// Google Play Console gibi siteler pencerelerinin zemin rengini bununla seçiyor; destek olmayınca zemin saydam kalıyor.
/// Kural `var(--wox-if-N)` okuyacak biçimde değiştirilir, sonuç kurala uyan öğelere yazılır.
enum StyleIf {
    static let userScript = WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageWatch.world)

    private static let script = #"""
    (() => {
      if (CSS.supports('color', 'if(else: red)')) return;
      const has = /(^|[^\w-])if\(\s*(style\(|media\(|supports\(|not\s|else\s*:)/i;
      const found = [];                 // { name, text, selector }
      const seen = new WeakMap();       // stil sayfası -> bakılan kural sayısı

      // Parantez ve tırnak içindekileri saymadan böler.
      const split = (text, mark, once) => {
        const out = []; let depth = 0, quote = '', from = 0;
        for (let i = 0; i < text.length; i++) {
          const c = text[i];
          if (c === '\\') { i++; continue; }
          if (quote) { if (c === quote) quote = ''; continue; }
          if (c === '"' || c === "'") quote = c;
          else if ('([{'.includes(c)) depth++;
          else if (')]}'.includes(c)) depth--;
          else if (c === mark && !depth) { out.push(text.slice(from, i)); from = i + 1; if (once) break; }
        }
        out.push(text.slice(from));
        return out;
      };
      const closing = (text, open) => {
        let depth = 0, quote = '';
        for (let i = open; i < text.length; i++) {
          const c = text[i];
          if (c === '\\') { i++; continue; }
          if (quote) { if (c === quote) quote = ''; continue; }
          if (c === '"' || c === "'") quote = c;
          else if (c === '(') depth++;
          else if (c === ')' && !--depth) return i;
        }
        return text.length;
      };

      // `get(ad)` öğedeki değeri verir.
      const resolve = (text, get, depth = 0) => {
        for (let i; depth < 8 && (i = text.search(/(^|[^\w-])var\(/)) >= 0; depth++) {
          const open = text.indexOf('(', i), end = closing(text, open);
          const [name, other] = split(text.slice(open + 1, end), ',', true);
          text = text.slice(0, open - 3) + (get(name.trim()) || other || '') + text.slice(end + 1);
        }
        return text.trim().replace(/\s+/g, ' ');
      };
      const holds = (text, get) => {
        text = text.trim();
        if (text === 'else') return true;
        for (const [word, all] of [['or', false], ['and', true]]) {
          const parts = []; let rest = text;
          for (;;) {
            const open = rest.indexOf('('), end = open < 0 ? -1 : closing(rest, open);
            const m = end < 0 ? null : rest.slice(end + 1).match(new RegExp('^\\s+' + word + '\\s+', 'i'));
            if (!m) break;
            parts.push(rest.slice(0, end + 1)); rest = rest.slice(end + 1 + m[0].length);
          }
          if (parts.length) { parts.push(rest); return all ? parts.every(p => holds(p, get)) : parts.some(p => holds(p, get)); }
        }
        if (/^not\s/i.test(text)) return !holds(text.slice(4), get);
        const open = text.indexOf('('), kind = text.slice(0, open).toLowerCase(), inner = text.slice(open + 1, closing(text, open)).trim();
        if (kind === '') return holds(inner, get);
        if (kind === 'media') return matchMedia(/^\(|^(not|only|all|screen|print)\b/i.test(inner) ? inner : `(${inner})`).matches;
        if (kind === 'supports') return CSS.supports(inner) || CSS.supports(`(${inner})`);
        if (kind !== 'style') return false;
        if (!inner.startsWith('--')) return holds(inner.replace(/\((\s*--)/g, 'style($1'), get);
        const [name, value] = split(inner, ':', true);
        const now = get(name.trim());
        return value === undefined ? now !== '' : resolve(now, get) === resolve(value, get);
      };
      const evaluate = (text, get) => {
        for (let i; (i = text.search(has)) >= 0;) {
          const open = text.indexOf('(', i), end = closing(text, open);
          let picked = '';
          for (const branch of split(text.slice(open + 1, end), ';')) {
            const [condition, value] = split(branch, ':', true);
            if (value !== undefined && holds(condition, get)) { picked = value.trim(); break; }
          }
          text = text.slice(0, open - 2) + picked + text.slice(end + 1);
        }
        return text.trim();
      };

      const states = /::?(before|after|placeholder|marker|selection|backdrop|first-line|first-letter)\b|:(hover|active|focus|focus-within|focus-visible)\b/g;
      const visit = (rules, parent) => {
        for (const rule of rules) {
          const selector = rule.selectorText === undefined ? parent
            : !parent ? rule.selectorText : rule.selectorText.includes('&') ? rule.selectorText.replaceAll('&', `:is(${parent})`) : `:is(${parent}) :is(${rule.selectorText})`;
          if (rule.style && selector && has.test(rule.cssText)) {
            const css = rule.cssText, open = css.indexOf('{');
            const own = split(css.slice(open + 1, css.lastIndexOf('}')), ';').filter(d => !d.includes('{')).map(d => split(d, ':', true)).filter(d => d.length === 2).map(([n, v]) => [n.trim(), v.trim()]);
            const fixed = Object.fromEntries(own);
            for (const [property, full] of own) {
              if (!has.test(full)) continue;
              const text = full.replace(/\s*!important$/i, ''), name = `--wox-if-${found.length}`;
              // Öğeye daha yazılmadan görünecek değer: koşul aynı kuralda belliyse sonucu, değilse "else".
              const first = evaluate(text, n => has.test(fixed[n] ?? '') ? '' : fixed[n] ?? '');
              rule.style.setProperty(property, `var(${name}, ${first})`, rule.style.getPropertyPriority(property) || (text === full ? '' : 'important'));
              found.push({ name, text, selector: selector.replace(states, '') || '*' });
            }
          }
          if (rule.cssRules?.length) visit(rule.cssRules, selector);
          if (rule.styleSheet) scan(rule.styleSheet);
        }
      };
      const scan = sheet => {
        try {
          const rules = sheet.cssRules, owner = sheet.ownerNode;
          if (seen.get(sheet) === rules.length) return;
          seen.set(sheet, rules.length);
          // Metni görülebilen stil sayfasında kurallara tek tek bakmaya gerek kalmaz.
          if (owner?.localName === 'style' && owner.textContent.trim() && !has.test(owner.textContent)) return;
          visit(rules, '');
        } catch {}                      // başka siteden gelen stil sayfası okunamaz
      };

      const apply = () => {
        // Bir sonuç ötekinin koşulunda kullanılabilir.
        for (let round = 0; round < 3; round++) {
          let changed = false;
          for (const { name, text, selector } of found) {
            let list; try { list = document.querySelectorAll(selector); } catch { continue; }
            const news = [];
            for (const e of list) {
              const style = getComputedStyle(e), value = evaluate(text, n => style.getPropertyValue(n).trim());
              if (e.style && e.style.getPropertyValue(name).trim() !== value) news.push([e, value]);
            }
            for (const [e, value] of news) e.style.setProperty(name, value);
            changed ||= news.length > 0;
          }
          if (!changed) break;
        }
      };

      let planned = false;
      const later = () => {
        if (planned || !found.length) return;
        planned = true;
        const run = () => { if (planned) { planned = false; apply(); } };
        requestAnimationFrame(run);     // çizilmeden hemen önce
        setTimeout(run, 200);           // gizli sayfada kare gelmez
      };
      const watcher = new MutationObserver(list => {
        const isStyle = n => n.localName === 'style' || n.localName === 'link' || n.parentNode?.localName === 'style';
        if (list.some(m => m.target.localName === 'style' || [...m.addedNodes].some(isStyle))) look(); else later();
      });
      const look = () => {
        const before = found.length;
        [...document.styleSheets, ...document.adoptedStyleSheets].forEach(scan);
        // Sınıf değişiklikleri yalnızca bu işlevi kullanan sayfalarda izlenir.
        if (!before && found.length) watcher.observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'id', 'hidden', 'open', 'dir'] });
        later();
      };
      watcher.observe(document, { childList: true, subtree: true });
      document.addEventListener('DOMContentLoaded', look);
      addEventListener('load', e => { if (e.target === document || e.target.localName === 'link') look(); }, true);
      matchMedia('(prefers-color-scheme: dark)').addEventListener('change', later);
      addEventListener('resize', later);
    })();
    """#
}
