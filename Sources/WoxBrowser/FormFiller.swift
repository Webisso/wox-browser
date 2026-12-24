import WebKit

/// Boş form alanlarını gerçekçi ama uydurma bilgilerle doldurur. Formu göndermez.
enum FormFiller {
    /// Doldurulan alan sayısı. Kart bilgisi, dosya ve dolu alanlara dokunulmaz.
    static func fill(in webView: WKWebView) async -> Int {
        (try? await webView.callAsyncJavaScript(script, contentWorld: PageWatch.world)) as? Int ?? 0
    }

    private static let script = #"""
    const pick = a => a[Math.floor(Math.random() * a.length)];
    const digits = c => Array.from({ length: c }, () => Math.floor(Math.random() * 10)).join('');
    const first = pick(['Ayşe', 'Mehmet', 'Zeynep', 'Emre', 'Elif', 'Can']), last = pick(['Yılmaz', 'Kaya', 'Demir', 'Çelik', 'Şahin']);
    const plain = s => s.toLowerCase().replaceAll('ı', 'i').normalize('NFD').replace(/[^a-z]/g, '');
    const user = plain(first) + digits(4), secret = 'Deneme123!';
    const fold = s => s.toLocaleLowerCase('tr').replaceAll('ı', 'i').normalize('NFD').replace(/[\u0300-\u036f]/g, '');
    const hint = e => fold([e.name, e.id, e.autocomplete, e.placeholder, e.getAttribute('aria-label'), ...[...(e.labels ?? [])].map(l => l.textContent)].filter(Boolean).join(' ').replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_\-.\[\]]/g, ' '));
    const pad = v => String(v).padStart(2, '0');
    const day = (y, m, d) => `${y}-${pad(m)}-${pad(d)}`;
    const now = new Date(), soon = new Date(now.getTime() + 7 * 864e5), soonDay = day(soon.getFullYear(), soon.getMonth() + 1, soon.getDate());
    const within = (e, v) => e.min && v < e.min ? e.min : e.max && v > e.max ? e.max : v;

    const textFor = h => {
      const has = r => r.test(h);
      if (has(/e ?-?posta|e ?mail/)) return `${user}@example.com`;
      if (has(/telefon|phone|\btel\b|gsm|mobil|cep/)) return '0555' + digits(7);
      if (has(/t\.?c\.? ?(kimlik|no)|tckn|kimlik no/)) return '10000000146';
      if (has(/vergi|tax/)) return '1234567890';
      if (has(/kullanici|user ?name|nick/)) return user;
      if (has(/soyad|surname|last ?name|family ?name/) && !has(/ad soyad|ad ve soyad|adi soyad/)) return last;
      if (has(/ad soyad|ad ve soyad|adi soyad|full ?name|cardholder/)) return `${first} ${last}`;
      if (has(/first ?name|given ?name|\badi?\b|\badiniz\b|\bisim\b/)) return first;
      if (has(/posta kodu|zip|postal/)) return '34710';
      if (has(/ilce|district/)) return 'Kadıköy';
      if (has(/sehir|city|\bil\b/)) return 'İstanbul';
      if (has(/ulke|country/)) return 'Türkiye';
      if (has(/adres|address|street/)) return `Örnek Mahallesi, Deneme Sokak No: ${1 + Math.floor(Math.random() * 90)}`;
      if (has(/sirket|firma|company|organi[sz]ation/)) return 'Deneme Yazılım A.Ş.';
      if (has(/web ?site|\burl\b/)) return 'https://example.com';
      if (has(/yas\b|\bage\b/)) return '30';
      if (has(/tutar|fiyat|price|amount|adet|miktar|quantity/)) return '10';
      if (has(/\bname\b/)) return `${first} ${last}`;
      return 'Deneme metni';
    };
    const set = (e, v) => {
      // Sayfanın çerçevesi (React vb.) değişikliği olaylardan öğrenir.
      e.focus({ preventScroll: true });
      e.value = v;
      if (e.value === '' && v !== '') return false;
      e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); e.blur();
      return true;
    };
    const check = e => { e.click(); return e.checked; };

    let count = 0; const groups = new Set(), before = document.activeElement;
    for (const e of document.querySelectorAll('input, textarea, select')) {
      if (e.disabled || e.readOnly || !e.checkVisibility({ opacityProperty: true, visibilityProperty: true })) {
        // Özel görünümlü onay kutularının asıl öğesi çoğu zaman gizlidir.
        if (e.disabled || !['checkbox', 'radio'].includes(e.type) || !e.labels?.length) continue;
      }
      const h = hint(e);
      if (/\bcc |kart no|card number|cvc|cvv|iban/.test(h) || /^cc-/.test(e.autocomplete ?? '')) continue;
      if (e.tagName === 'SELECT') {
        if (e.value && e.selectedIndex > 0) continue;
        const o = [...e.options].find((o, i) => !o.disabled && o.value && (i > 0 || e.options.length === 1));
        if (o && set(e, o.value)) count++;
        continue;
      }
      if (e.type === 'radio') {
        const key = e.form ? [...document.forms].indexOf(e.form) + e.name : e.name;
        if (groups.has(key)) continue; groups.add(key);
        const all = [...document.querySelectorAll('input[type=radio]')].filter(r => r.name === e.name && r.form === e.form);
        if (!all.some(r => r.checked) && check(e)) count++;
        continue;
      }
      if (e.type === 'checkbox') { if (e.required && !e.checked && check(e)) count++; continue; }
      if (e.value) continue;
      let v;
      switch (e.type) {
        case 'email': v = `${user}@example.com`; break;
        case 'tel': v = '0555' + digits(7); break;
        case 'url': v = 'https://example.com'; break;
        case 'password': v = secret; break;
        case 'number': {
          const min = e.min === '' ? 1 : Number(e.min), max = e.max === '' ? Infinity : Number(e.max), want = Number(textFor(h)) || 10;
          const step = Number(e.step) || 1; let x = Math.min(Math.max(want, min), max);
          x = min + Math.floor((x - min) / step) * step; v = String(x); break;
        }
        case 'date': v = within(e, /dogum|birth/.test(h) ? '1990-05-15' : soonDay); break;
        case 'datetime-local': v = within(e, soonDay + 'T10:00'); break;
        case 'month': v = within(e, soonDay.slice(0, 7)); break;
        case 'time': v = within(e, '10:00'); break;
        case 'text': case 'textarea': v = textFor(h); if (e.tagName === 'TEXTAREA' && v === 'Deneme metni') v = 'Bu, formu denemek için yazılmış örnek bir metindir.'; break;
        default: continue;
      }
      if (e.maxLength > 0) v = v.slice(0, e.maxLength);
      if (set(e, v)) count++;
    }
    before?.focus?.({ preventScroll: true });
    return count;
    """#
}
