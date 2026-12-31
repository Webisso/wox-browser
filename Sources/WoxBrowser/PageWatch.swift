import WebKit

/// Sayfaya eklenen küçük betik: kullanıcının doldurduğu alanları izler.
/// Ayrı bir "content world" içinde çalışır; sayfanın kendi kodu onu göremez.
enum PageWatch {
    static let world = WKContentWorld.world(name: "wox")
    static let isDirty = "return globalThis.woxIsDirty ? woxIsDirty() : false"

    /// Sayfanın bildirdiği ikon; büyük olan yeğlenir.
    static let iconURL = """
        const size = l => parseInt(l.getAttribute('sizes')) || 0;
        const all = [...document.querySelectorAll('link[rel~="icon" i], link[rel="apple-touch-icon" i]')]
            .filter(l => l.href).sort((a, b) => size(b) - size(a));
        return all[0]?.href ?? null;
        """

    static func install(on controller: WKUserContentController) {
        controller.add(Handler(), contentWorld: world, name: "wox")
        PasswordForms.install(on: controller)
        InstallPrompt.install(on: controller)
        SiteAPIs.install(on: controller)
        setScripts(on: controller, extra: [])
    }

    /// WebKit tek bir betiği kaldıramıyor; değişince hepsi yeniden eklenir.
    static func setScripts(on controller: WKUserContentController, extra: [WKUserScript]) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false, in: world))
        extra.forEach(controller.addUserScript)
    }

    private final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            // Denetleyici bütün sekmelerde ortak; doğru sekmeyi görünümünden buluyoruz.
            guard let webView = message.webView else { return }
            (webView.navigationDelegate as? TabDelegate)?.formEdited(in: message.frameInfo, of: webView)
        }
    }

    private static let script = """
    (() => {
      const edited = new Map();   // alan -> düzenlemeden önceki değer
      let reported = false;
      const textual = e => 'value' in e && e.tagName !== 'SELECT'
          && !['checkbox', 'radio', 'file', 'range', 'color'].includes(e.type);
      const current = e => textual(e) ? e.value : (e.isContentEditable ? e.textContent : undefined);
      const target = ev => {
        const e = ev.composedPath()[0];
        if (!(e instanceof Element)) return null;
        let root = e;             // zengin metin kutusunun en dıştaki düzenlenebilir öğesi
        while (root.isContentEditable && root.parentElement?.isContentEditable) root = root.parentElement;
        return root;
      };
      const before = new WeakMap();
      const remember = ev => { const e = target(ev); if (e && !before.has(e)) before.set(e, current(e)); };
      addEventListener('focusin', remember, true);
      addEventListener('beforeinput', remember, true);

      const mark = ev => {
        if (!ev.isTrusted) return;   // sayfanın kendi ürettiği olaylar kullanıcı girişi değildir
        const e = target(ev);
        if (!e) return;
        edited.set(e, before.get(e) ?? '');
        if (!reported) { reported = true; webkit.messageHandlers.wox.postMessage(null); }
      };
      addEventListener('input', mark, true);
      addEventListener('change', mark, true);

      globalThis.woxIsDirty = () => {
        for (const [e, original] of edited) {
          if (!e.isConnected) { edited.delete(e); continue; }
          const now = current(e);
          // Değeri okunamayan alan (seçim kutusu, dosya, kapalı bileşen) dolu sayılır.
          if (now === undefined || now !== original) return true;
        }
        return false;
      };
    })();
    """
}
