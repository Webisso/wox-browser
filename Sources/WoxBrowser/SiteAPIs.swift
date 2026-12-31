import WebKit

/// WebKit'in Mac uygulamalarında çalıştırmadığı iki özelliği sayfalara biz sağlarız:
/// konum (`navigator.geolocation` hiç yanıt vermez) ve bildirimler (`Notification.requestPermission` hep reddeder).
/// Sayfaya eklenen betik bu çağrıları tarayıcıya iletir; izin kararı ve asıl iş `SiteAccess`'tedir.
/// Sınırlar: service worker'ın kendi gösterdiği bildirimler ve site kapalıyken gelen push bildirimleri yoktur.
enum SiteAPIs {
    static let handlerName = "woxIzin"
    /// `Notification.permission` anında yanıt ister; WebKit'te sayfanın bekleyebildiği tek çağrı `prompt()` olduğundan
    /// bu metinle gelen `prompt` pencere açmaz, izin durumunu döndürür.
    static let stateQuestion = "\u{1}wox-bildirim-izni"

    static func install(on controller: WKUserContentController) {
        controller.addScriptMessageHandler(Handler(), contentWorld: .page, name: handlerName)
    }

    static let userScript = WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)

    private final class Handler: NSObject, WKScriptMessageHandlerWithReply {
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
            guard let webView = message.webView, let body = message.body as? [String: Any],
                  let delegate = webView.navigationDelegate as? TabDelegate else { return (nil, nil) }
            return (await delegate.siteMessage(body, in: message.frameInfo, of: webView), nil)
        }
    }

    private static let script = """
    (() => {
      const handler = window.webkit?.messageHandlers?.\(handlerName);
      if (!handler || !isSecureContext) return;
      const post = handler.postMessage.bind(handler);
      const page = crypto.randomUUID();
      const send = (t, more) => post({ t, page, ...more });
      const make = (proto, values) => Object.create(proto, Object.fromEntries(
        Object.entries(values).map(([k, value]) => [k, { value, enumerable: true }])));

      // Tarayıcıdan gelen olaylar (konum güncellemesi, bildirime tıklama): dinleyen oldukça sorulur.
      const sinks = new Map();
      let pumping = false;
      const pump = async () => {
        if (pumping) return;
        pumping = true;
        try {
          while (sinks.size) {
            const events = await send('events').catch(() => null);
            if (!events) break;
            for (const e of events) sinks.get(e.id)?.(e);
          }
        } finally { pumping = false; }
      };

      // MARK: Konum
      if (navigator.geolocation && window.GeolocationPosition) {
        const position = p => make(GeolocationPosition.prototype, {
          coords: make(GeolocationCoordinates.prototype, {
            latitude: p.latitude, longitude: p.longitude, accuracy: p.accuracy, altitude: p.altitude ?? null,
            altitudeAccuracy: p.altitudeAccuracy ?? null, heading: p.heading ?? null, speed: p.speed ?? null }),
          timestamp: p.timestamp });
        const failure = (code, message) => make(GeolocationPositionError.prototype, { code, message });
        const report = (r, success, error) => r && !r.code ? success(position(r)) : error?.(failure(r?.code ?? 2, r?.message ?? 'Konum bulunamadı'));
        let lastWatch = 0;
        const api = {
          getCurrentPosition(success, error, options) {
            if (typeof success !== 'function') throw new TypeError('Argument 1 must be a function');
            const exact = !!options?.enableHighAccuracy, limit = options?.timeout;
            send('allow', { kind: 'konum' }).then(state => {
              if (state !== 'granted') return error?.(failure(1, 'Kullanıcı konum izni vermedi'));
              // Süre, izin verildikten sonra işlemeye başlar.
              let done = false;
              const finish = f => { if (!done) { done = true; clearTimeout(timer); f(); } };
              const timer = Number.isFinite(limit) ? setTimeout(() => finish(() => error?.(failure(3, 'Konum zamanında bulunamadı'))), Math.max(0, limit)) : 0;
              send('locate', { exact }).then(r => finish(() => report(r, success, error)), () => finish(() => report(null, success, error)));
            }, () => error?.(failure(2, 'Konum bulunamadı')));
          },
          watchPosition(success, error, options) {
            if (typeof success !== 'function') throw new TypeError('Argument 1 must be a function');
            const number = ++lastWatch, id = 'w' + number;
            sinks.set(id, r => report(r, success, error));
            send('watch', { id, exact: !!options?.enableHighAccuracy }).then(ok => {
              if (!ok && sinks.delete(id)) error?.(failure(1, 'Kullanıcı konum izni vermedi'));
            }, () => sinks.delete(id));
            pump();
            return number;
          },
          clearWatch(number) { if (sinks.delete('w' + number)) send('unwatch', { id: 'w' + number }); },
        };
        for (const name of Object.keys(api)) {
          Object.defineProperty(Geolocation.prototype, name, { value: api[name], writable: true, configurable: true, enumerable: true });
        }
      }

      // MARK: Bildirimler
      const ask = window.prompt.bind(window);
      let known = 'default', knownAt = -Infinity;
      const permission = () => {
        if (performance.now() - knownAt > 1000) {
          try { known = ask('\(stateQuestion)') || 'default'; } catch { known = 'default'; }
          knownAt = performance.now();
        }
        return known;
      };
      let lastNotice = 0;
      class Notification extends EventTarget {
        static get permission() { return permission(); }
        static get maxActions() { return 0; }
        static requestPermission(callback) {
          // Safari'deki gibi: kullanıcı bir şeye basmadan sorulmaz.
          const asked = permission() === 'default' && !navigator.userActivation?.isActive
            ? Promise.resolve('default') : send('allow', { kind: 'bildirim' }).catch(() => 'denied');
          const result = asked.then(state => { known = state; knownAt = performance.now(); return state; });
          if (typeof callback === 'function') result.then(callback);
          return result;
        }
        #id = 'n' + (++lastNotice);
        constructor(title, options) {
          if (!arguments.length) throw new TypeError('Not enough arguments');
          super();
          const o = options ?? {}, values = {
            title: String(title), body: String(o.body ?? ''), tag: String(o.tag ?? ''), icon: String(o.icon ?? ''), lang: String(o.lang ?? ''),
            dir: o.dir ?? 'auto', data: o.data ?? null, silent: o.silent ?? null, requireInteraction: !!o.requireInteraction,
            badge: String(o.badge ?? ''), image: String(o.image ?? ''), renotify: !!o.renotify, timestamp: o.timestamp ?? Date.now(), actions: Object.freeze([]) };
          for (const [k, value] of Object.entries(values)) Object.defineProperty(this, k, { value, enumerable: true });
          for (const type of ['click', 'show', 'close', 'error']) {
            this['on' + type] = null;
            this.addEventListener(type, e => { const f = this['on' + type]; if (typeof f === 'function') f.call(this, e); });
          }
          const id = this.#id;
          sinks.set(id, e => {
            if (e.type === 'close') sinks.delete(id);
            this.dispatchEvent(new Event(e.type, { cancelable: e.type === 'click' }));
          });
          send('notify', { id, title: values.title, body: values.body, tag: values.tag, silent: !!o.silent }).then(r => {
            if (r === 'shown') { this.dispatchEvent(new Event('show')); pump(); return; }
            sinks.delete(id);
            this.dispatchEvent(new Event('error'));
          }, () => { sinks.delete(id); this.dispatchEvent(new Event('error')); });
        }
        close() {
          if (!sinks.delete(this.#id)) return;
          send('close', { id: this.#id });
          this.dispatchEvent(new Event('close'));
        }
      }
      Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });
      if (window.ServiceWorkerRegistration) {
        // Sayfadan çağrılan `registration.showNotification` da gösterilir; service worker'ın kendi çağrısı bize ulaşmaz.
        ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
          return permission() === 'granted' ? (new Notification(title, options), Promise.resolve())
            : Promise.reject(new TypeError('Bildirim izni verilmedi'));
        };
        ServiceWorkerRegistration.prototype.getNotifications = () => Promise.resolve([]);
      }

      // MARK: navigator.permissions
      if (window.Permissions && navigator.permissions) {
        const query = Permissions.prototype.query;
        const kinds = { geolocation: 'konum', notifications: 'bildirim' };
        Permissions.prototype.query = function (descriptor) {
          const name = descriptor?.name, kind = kinds[name];
          if (!kind) return query.call(this, descriptor);
          return send('state', { kind }).then(state => {
            const status = new EventTarget();
            Object.setPrototypeOf(status, PermissionStatus.prototype);
            return Object.defineProperties(status, {
              name: { value: name, enumerable: true }, state: { value: state === 'default' ? 'prompt' : state, enumerable: true },
              onchange: { value: null, writable: true, enumerable: true } });
          });
        };
      }
    })();
    """
}
