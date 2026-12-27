import WebKit

/// Giriş formlarını tanıyan sayfa betiği. Ayrı dünyada çalışır: sayfanın kodu ne bu işlevleri ne de gönderilen iletileri görür.
/// Sayfaya hiçbir zaman kullanıcı seçmeden şifre yazılmaz.
enum PasswordForms {
    static let handler = "woxPassword"

    static func install(on controller: WKUserContentController) {
        controller.add(Handler(), contentWorld: PageWatch.world, name: handler)
    }

    static var userScript: WKUserScript {
        WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageWatch.world)
    }

    private final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let webView = message.webView, let body = message.body as? [String: Any] else { return }
            (webView.navigationDelegate as? TabDelegate)?.passwordForm(body, in: message.frameInfo, of: webView)
        }
    }

    /// Sayfada görünen bir şifre kutusu var mı? Sayfa henüz hazır değilse nil.
    static let isShown = "return document.readyState === 'loading' ? null : !!globalThis.woxPassword?.shown()"
    /// Listede kaç satır olduğunu bildirir; 0: kapalı.
    static let setMenu = "globalThis.woxPassword?.menu(count)"
    /// Çerçeve bu arada başka bir siteye geçtiyse hiçbir şey yazmaz.
    static let fill = """
        if (location.protocol !== scheme + ':' || location.hostname.replace(/^\\[|\\]$/g, '') !== host || (Number(location.port) || 0) !== port) return false;
        return globalThis.woxPassword?.fill(user, password) ?? false;
        """

    private static let script = #"""
    (() => {
      const send = m => webkit.messageHandlers.woxPassword.postMessage(m);
      const known = new Set();        // şifre yazılan kutular; "göster" düğmesi türünü değiştirse de tanınır
      let anchor = null, count = 0, index = -1, lastUser = '';

      const input = e => e instanceof HTMLInputElement;
      const hint = e => [e.name, e.id, e.autocomplete, e.placeholder, e.getAttribute('aria-label')].join(' ').toLocaleLowerCase('en');
      const visible = e => e.isConnected && !e.disabled && e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden';
      const isPassword = e => input(e) && (e.type === 'password' || known.has(e)) && !/\bcc-|cvv|cvc|csc\b|one-time|\botp\b/.test(hint(e));
      const isText = e => input(e) && ['text', 'email', 'tel'].includes(e.type) && !known.has(e) && !/one-time|\botp\b|captcha|search/.test(hint(e));
      const scope = e => e.form ?? e.getRootNode();
      const inputs = e => [...scope(e).querySelectorAll('input')];
      const passwords = e => inputs(e).filter(i => isPassword(i) && visible(i));
      const named = e => /\busername\b/.test(e.autocomplete) || /user.?name|user.?id|login|identifier|kullan[ıi]c[ıi]/.test(hint(e));

      // Şifre kutusunun kullanıcı adı: önce adı belli olan, yoksa hemen üstündeki kutu.
      const userField = p => {
        const all = inputs(p), above = all.slice(0, all.indexOf(p)).filter(i => isText(i) && visible(i)).reverse();
        return above.find(i => /\busername\b/.test(i.autocomplete)) ?? above.find(named) ?? above.find(i => i.type === 'email') ?? above[0] ?? null;
      };
      const userName = p => {
        const shown = userField(p)?.value.trim();
        if (shown) return shown;
        // İki adımlı girişlerde ad gizli bir kutuda ya da önceki adımda kalır.
        const hidden = inputs(p).find(i => i !== p && !isPassword(i) && i.value && (/\busername\b/.test(i.autocomplete) || (/^(hidden|email|text)$/.test(i.type) && /^(user.?name|email|login|identifier)$/i.test(i.name || i.id))));
        return hidden?.value.trim() || lastUser;
      };
      const isUser = e => {
        if (!isText(e)) return false;
        const p = passwords(e);
        if (p.length) return p.some(i => userField(i) === e);
        if (/\busername\b/.test(e.autocomplete)) return true;
        const place = location.host + location.pathname + ' ' + (e.form?.getAttribute('action') ?? '');
        return (named(e) || e.type === 'email' || /e.?mail|e.?posta/.test(hint(e))) && /log.?in|sign.?in|auth|account|giri[sş]|oturum/i.test(place);
      };

      const close = () => { if (count) { count = 0; index = -1; send({ t: 'close' }); } };
      const open = e => {
        anchor = e;
        const r = e.getBoundingClientRect(), v = visualViewport, s = v?.scale ?? 1;
        send({ t: 'open', x: (r.x - (v?.offsetLeft ?? 0)) * s, y: (r.y - (v?.offsetTop ?? 0)) * s, w: r.width * s, h: r.height * s });
      };

      // Yeni şifre formlarında tekrar edilen, yoksa "yeni" diye işaretli, yoksa sonuncu kutu.
      const chosen = list => {
        const v = list.map(i => i.value);
        return list.find((i, n) => v.indexOf(i.value) !== n) ?? list.find(i => /new-password/.test(i.autocomplete)) ?? list[list.length - 1];
      };
      const attempt = from => {
        for (const e of known) if (!e.isConnected) known.delete(e);
        const near = from && input(from) ? inputs(from) : from instanceof HTMLFormElement ? [...from.querySelectorAll('input')] : null;
        let list = [...known].filter(i => isPassword(i) && i.value && visible(i));
        if (near) { const own = list.filter(i => near.includes(i)); if (own.length || from instanceof HTMLFormElement) list = own; }
        if (list.length) return send({ t: 'login', user: userName(list[0]), password: chosen(list).value });
        if (lastUser) send({ t: 'user', user: lastUser });
      };

      addEventListener('click', ev => {
        if (!ev.isTrusted) return;
        const path = ev.composedPath(), e = path[0];
        if (isPassword(e) || isUser(e)) return open(e);
        const button = path.find(n => n instanceof Element && n.matches('button, input[type=submit], input[type=button], input[type=image], [role=button]'));
        if (button) attempt(null);
      }, true);
      addEventListener('submit', ev => attempt(ev.target), true);
      addEventListener('input', ev => {
        const e = ev.composedPath()[0];
        if (input(e) && e.type === 'password') known.add(e);
        else if (ev.isTrusted && isText(e) && isUser(e)) lastUser = e.value.trim();
        if (ev.isTrusted) close();
      }, true);
      addEventListener('keydown', ev => {
        if (!ev.isTrusted || ev.isComposing) return;
        const e = ev.composedPath()[0], step = { ArrowDown: 1, ArrowUp: -1 }[ev.key];
        const stop = () => { ev.preventDefault(); ev.stopImmediatePropagation(); };
        if (count && step) { stop(); index = (index + step + count) % count; if (index < 0) index = count - 1; return send({ t: 'move', index }); }
        if (count && ev.key === 'Enter' && index >= 0) { stop(); return send({ t: 'pick', index }); }
        if (count && ev.key === 'Escape') { stop(); return close(); }
        if (step === 1 && (isPassword(e) || isUser(e))) return open(e);
        if (ev.key === 'Enter' && (isPassword(e) || isText(e))) attempt(e);
      }, true);
      addEventListener('focusout', close, true);
      addEventListener('scroll', close, true);
      addEventListener('resize', close);
      addEventListener('pagehide', close);

      const write = (e, value) => {
        e.focus();
        e.value = value;
        e.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertReplacementText', data: value }));
        e.dispatchEvent(new Event('change', { bubbles: true }));
      };
      globalThis.woxPassword = {
        shown: () => [...document.querySelectorAll('input[type=password]'), ...known].some(e => isPassword(e) && visible(e)),
        menu: n => { count = n; index = -1; },
        fill: (user, password) => {
          const at = anchor;
          if (!at || !visible(at)) return false;
          const p = isPassword(at) ? at : passwords(at).find(i => !/new-password/.test(i.autocomplete)) ?? null;
          const u = isPassword(at) ? userField(at) : at;
          if (user) lastUser = user;
          if (u && user && !u.readOnly && u.value !== user) write(u, user);
          if (p) { known.add(p); write(p, password); }
          return true;
        },
      };
    })();
    """#
}
