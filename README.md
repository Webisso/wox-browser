<div align="center">

<img src="docs/logo.png" width="112" alt="WoxBrowser logosu">

# WoxBrowser

**Mac için sade ve hızlı tarayıcı.**

[![Sürüm](https://img.shields.io/github/v/release/Webisso/wox-browser?label=s%C3%BCr%C3%BCm&color=F26B3A)](https://github.com/Webisso/wox-browser/releases/latest)
[![İndirme](https://img.shields.io/github/downloads/Webisso/wox-browser/total?label=indirme&color=1E293B)](https://github.com/Webisso/wox-browser/releases)
[![macOS](https://img.shields.io/badge/macOS-26%2B-1E293B?logo=apple)](#kurulum)
[![İşlemci](https://img.shields.io/badge/Apple%20silicon%20%7C%20Intel-1E293B)](#kurulum)
[![Homebrew](https://img.shields.io/badge/Homebrew-cask-FBB040?logo=homebrew&logoColor=white)](#homebrew-ile)

### [⬇️ Mac için indir](https://github.com/Webisso/wox-browser/releases/latest/download/WoxBrowser.dmg)

[Neler var?](#neler-var) · [Kurulum](#kurulum) · [Güncelleme](#güncelleme) · [Sık sorulanlar](#sık-sorulanlar) · [Geliştiriciler için](README.dev.md)

</div>

![Yeni sekme sayfası](docs/yeni-sekme.png)

## Neler var?

**Günlük gezinme**
- **Hafif:** Mac'in kendi web motorunu kullanır. Bakmadığın sekmeler uyur, tıklayınca geri gelir.
- **Profiller:** İş ve özel hayatın oturumları, sekmeleri ve yer işaretleri birbirine karışmaz.
- **Sekme grupları:** Sekmeleri renkli gruplarda topla, kaldığın yerden devam et.
- **Pencereler:** Sekmeyi şeritten dışarı sürükle, kendi penceresi olsun. Başka pencerenin şeridine bırakınca geri katılır.
- **Pencere içinde pencere:** Videoyu küçük bir pencerede izlerken başka işine bak.
- **Yer işaretleri:** Sürükleyerek sırala, klasöre koy. Chrome'dan ya da Safari'den aktarabilir, yöneticisinde arayıp düzenleyebilirsin.
- **Sana göre yeni sekme:** Rengini, kartlarını ve favorilerini kendin seç.
- **Siteyi uygulama yap:** Adres çubuğundaki yükle düğmesiyle site kendi penceresi ve Dock simgesiyle açılır. Ayarlar › Uygulamalar'dan kaldırılır.
- **Uygulamaya geçiş:** Bir site Mac'indeki uygulamayı açmak isterse sorar, istersen o site için hatırlar.
- **Öneriler:** Adres çubuğu yazarken geçmişinden, yer işaretlerinden ve arama motorundan önerir.
- **Varsayılan tarayıcı:** Ayarlar › Genel'den seç, başka uygulamalarda tıkladığın bağlantılar burada açılsın.
- **Dosyalar:** Dosyayı sekme şeridine bırak, sekmede açılsın.
- **Widget'lar:** Saat, hava durumu, döviz ve takvim; dörder çeşit, hepsi ayrı ayrı açılıp kapanır.

**Sunucularına SSH ile bağlan** (sağ üstteki terminal simgesi)
- Sunucuyu bir kez ekle, sonra tek tıkla bağlan; terminal sekmede açılır.
- Şifreyle ya da özel anahtar dosyasıyla giriş. İstersen bağlanınca bir komut çalışsın.
- Her profilin sunucuları ayrıdır.
- Terminali tam ekran sekmede ya da sayfanın yanındaki panelde aç; varsayılanı Ayarlar › Geliştirici'den seç.

**Veritabanlarını yönet** (sağ üstteki silindir simgesi)
- MySQL ve MariaDB sunucularını kaydet, tek tıkla bağlan; her bağlantı kendi sekmesinde açılır. Doğrudan ya da kayıtlı bir SSH sunucun üzerinden (tünel) bağlanır.
- Solda veritabanları ve tablolar; tabloya tıkla, verisi sayfa sayfa gelsin. Başlığa tıklayarak sırala, "Süz" ile koşul ekle ya da kendi SQL koşulunu yaz.
- Hücreye çift tıklayıp düzenle, satır ekle ya da sil. Değişiklikler önce işaretlenir; "Uygula" deyince hepsi tek işlemde yazılır, biri tutmazsa hiçbiri uygulanmaz. Uygulamadan önce çalışacak SQL'i görebilirsin.
- Sorgu sekmesinde SQL yaz: renklendirme, tablo ve sütun adı tamamlama (Esc), ⌘↩ ile çalıştır, ⌘. ile durdur. Sorgularını sunucuya kaydet, sonra soldan tek tıkla aç.
- Dışa aktar: tablo, süzülmüş ya da seçili satırlar ve sorgu sonucu CSV, JSON ya da SQL olarak; veritabanının tamamı SQL dökümü olarak. İçe aktar: CSV ve JSON (sütun eşleştirmeli) ya da SQL dosyası.
- Sütunlar, indeksler, ilişkiler ve tablonun `CREATE` cümlesi ayrı bölümlerde.

**Claude ile sohbet** (sağ üstteki yıldızlar)
- Sayfanın yanında açılan panelde ya da ayrı sekmede sohbet et, modelini seç.
- Kendi Claude API anahtarını kullanırsın: Ayarlar › Claude. İstersen her profile ayrı anahtar ver.
- Eski sohbetlerin Mac'inde saklanır, arayıp devam edebilirsin.

**Görsel üretme ve düzenleme** (sağ üstteki resim simgesi)
- Nano Banana 2 ya da Seedream 5.5 ile yazıdan görsel üret veya eklediğin görseli düzenlet.
- Çözünürlük, en boy oranı, saydam arka plan gibi model ayarlarının hepsi elinin altında. Tahmini ücreti üretmeden önce, gerçek ücreti sonuçla birlikte görürsün.
- Öncesini ve sonrasını kaydırarak karşılaştır, beğendiğini indir ya da üzerinde çalışmaya devam et.
- Kendi Wiro anahtarını kullanırsın: Ayarlar › Görsel AI. İstersen her profile ayrı anahtar ver.

**İnternet hız testi** (sihirli değneğin solundaki gösterge)
- İndirme, yükleme ve gecikmeyi yandaki panelde ölç, önceki testlerle karşılaştır.
- Genel ve yerel IP, sağlayıcı, modem, DNS, VPN ve Wi-Fi bilgilerini gör, tıklayıp kopyala.

**Sayfa hızı** (çekiç menüsü)
- Yayındaki sitenin mobil ve masaüstü Lighthouse puanını yandaki panelde gör.

**Elinin altındaki araçlar** (sağ üstteki sihirli değnek)
- Reklam ve izleyici engelleme, sayfa karartma
- Görünen alanın, tüm sayfanın ya da tek bir öğenin ekran görüntüsü
- Sayfanın QR kodu, renk seçici, yazı tipi bilgisi, cetvel
- Kopyalamayı engelleyen sitelerde engeli kaldırma

**Site yapanlar ve yönetenler için**
- Çalışan yerel sunucular, telefon, tablet ve masaüstü görünümü yan yana
- Alt alan adı, DNS, yönlendirme, WHOIS ve sertifika bilgisi
- Boş alan adı arama: adı yaz, hangi uzantılarda boş olduğunu gör
- Çerez ve yerel depo yöneticisi, düzenli JSON görünümü

![Alan adı sorgusu](docs/sorgu.png)

## Kurulum

macOS 26 (Tahoe) veya üstü gerekir. Apple silicon ve Intel Mac'lerde çalışır.

### DMG ile

1. **[WoxBrowser.dmg](https://github.com/Webisso/wox-browser/releases/latest/download/WoxBrowser.dmg)** dosyasını indirip aç.
2. **WoxBrowser**'ı **Applications** klasörüne sürükle.
3. Aç. İlk seferde aşağıdaki adım gerekir.

### Homebrew ile

```bash
brew tap webisso/wox-browser https://github.com/Webisso/wox-browser
brew install --cask wox-browser
```

### İlk açılış

WoxBrowser, Webisso LLC adına imzalıdır ve Apple'ın denetiminden geçer. macOS ilk açılışta uygulamanın internetten indirildiğini söyler, **Aç**'a basman yeterli.

## Güncelleme

<img src="docs/soru.png" width="460" alt="Yeni sürüm penceresi">

Yeni sürüm çıkınca WoxBrowser açılışta sorar: **Şimdi Güncelle**, **Sonra Güncelle** ya da **Bu Sürümü Atla**. İndirip kurar ve yeniden açılır, sekmelerin geri gelir.

Kendin bakmak istersen **WoxBrowser › WoxBrowser Hakkında** penceresindeki **Güncellemeleri Denetle**'ye bas. Açılıştaki denetimi **Ayarlar › Genel** bölümünden kapatabilirsin.

## İşe yarayan kısayollar

| Kısayol | Ne yapar |
|---|---|
| ⌘K | Komut paleti: sekme, yer işareti veya komut ara |
| ⌘N, ⌘W | Sekme aç, kapat |
| ⇧⌘T | Son kapanan sekmeyi yeniden aç |
| ⌘1 … ⌘8, ⌘9 | O sıradaki sekmeye, son sekmeye geç |
| ⌘L | Adres çubuğuna git |
| ⌘D | Sayfayı yer işaretlerine ekle |
| ⌥⌘A | Claude panelini aç veya kapat |
| ⇧⌘A | Görsel panelini aç veya kapat |
| ⇧⌘N | Geçici pencere |
| ⇧⌘S | Tüm sayfanın ekran görüntüsü |
| ⌥⌘P | Videoyu pencere içinde pencere yap |
| ⇧⌘D | Sayfaları karart |
| ⌥⌘B | Yer işareti yöneticisi |
| ⇧⌘B | Yer işareti çubuğunu bulunduğun yerde göster veya gizle |

## Sık sorulanlar

**Verilerim nereye gidiyor?**
Geçmişin, yer işaretlerin ve ayarların Mac'inde kalır; hesap açman gerekmez. Uygulama açılışta yeni sürüm için GitHub'a bakar. Adres çubuğuna yazdığın aramalar, öneri getirmek için seçtiğin arama motoruna gönderilir; bunu Ayarlar › Genel'den kapatabilirsin, geçici pencerede hiç gönderilmez. Alan adı sorgusunu ya da boş alan adı aramasını kullanırsan yazdığın ad, sonucu veren servislere gönderilir. Hava durumu widget'ı açıksa aradığın şehrin adı ve seçtiğinin konumu Open-Meteo'ya gönderilir, döviz widget'ı açıksa kurlar Merkez Bankası'ndan indirilir. Claude sohbetinde yazdıkların Anthropic'e gider; açık sayfaların gönderilmez. Görsel üretirken yazdığın istek ve eklediğin görseller Wiro'ya ve seçtiğin modelin sağlayıcısına gider; görsellerdeki konum gibi gizli bilgiler önce silinir. Hız testi panelini açınca bağlantı bilgilerin için Cloudflare'e, sağlayıcının adı için DNS sunucuna sorulur; ölçüm de Cloudflare ile yapılır. Sayfa hızını ölçtüğünde o sayfanın adresi Google PageSpeed Insights'a gönderilir. API anahtarların macOS Anahtar Zinciri'nde durur.

**SSH bağlantısını ne kuruyor?**
Mac'inin kendi `ssh` programı; `~/.ssh` ayarların ve bilinen sunucuların geçerlidir. Sunucu şifresi ya da anahtar parolası site şifrelerin gibi şifreli durur, istersen hiç kaydetmez, bağlanırken yazarsın. Anahtar dosyan kopyalanmaz, yalnızca yolu saklanır. Sunucu adresi, kullanıcı adı ve başlangıç komutu dosyada okunabilir durur; komuta şifre yazma. PuTTY (.ppk) anahtarını önce OpenSSH biçimine çevirmen gerekir.

**Veritabanına ne bağlanıyor?**
WoxBrowser'ın kendisi; ek bir program ya da sürücü kurmazsın. Sunucu destekliyorsa bağlantı şifrelenir (TLS), istersen zorunlu tutarsın. SSH tüneli seçersen Mac'inin kendi `ssh` programı kullanılır. Veritabanı şifresi site şifrelerin gibi şifreli durur; istersen kaydetmez, bağlanırken yazarsın. Sunucu adresi, kullanıcı adı ve kayıtlı sorguların dosyada okunabilir durur; sorguya şifre yazma. Şimdilik yalnızca MySQL ve MariaDB.

**Şifrelerim nerede duruyor?**
Yalnızca bu Mac'te, şifreli bir dosyada. Dosyayı açan anahtar Mac'inin güvenlik çipindedir ve oradan çıkarılamaz; dosya kopyalansa da başka bir bilgisayarda açılmaz. Bu yüzden Mac'in bozulursa ya da değiştirirsen kayıtlı şifreler geri getirilemez, önemli olanları başka bir yerde de tut. Site adları ve kullanıcı adları dosyada okunabilir durur. İlk kullanımda Touch ID ya da Mac parolan sorulur, Mac kilitlenince yeniden sorulur. Güvensiz (http) sitelerde ve geçici pencerede şifre ne kaydedilir ne doldurulur.

**Chrome eklentileri çalışır mı?**
Hayır. En çok aranan araçlar içinde geliyor.

**Geçiş anahtarı (passkey) ile girebilir miyim?**
Şimdilik hayır. Apple bunun için tarayıcılara ayrıca izin veriyor. O zamana kadar siteye parolanla ya da önerdiği başka bir yolla gir.

**Nasıl kaldırırım?**
Uygulamayı Çöp Sepeti'ne at ya da `brew uninstall --cask wox-browser` yaz. Verilerini de silmek için `brew uninstall --zap --cask wox-browser` kullan.

**Bir sorun buldum.**
[Buradan bildir](https://github.com/Webisso/wox-browser/issues). Sürümünü Hakkında penceresinde görebilirsin.
