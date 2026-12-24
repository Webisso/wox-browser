# WoxBrowser

macOS için kişisel, hafif tarayıcı. Swift + SwiftUI + sistemdeki WebKit; harici bağımlılık yok.

```bash
./build.sh        # derler: dist/WoxBrowser.app
./build.sh run    # derler ve açar
./build.sh test   # testler
```

Xcode'da açmak için `Package.swift` dosyasını aç.

- **Veriler:** `~/Library/Application Support/WoxBrowser` (`ayarlar.json`, `profiller.json`, her profil için `profiller/<kimlik>/`)
- **Site verileri:** her profilin ayrı bir WebKit deposu var (`~/Library/WebKit/local.woxbrowser`)
- **Deneme verisiyle açma:** `open dist/WoxBrowser.app --args -dataDir /bir/klasör`

## Geliştirici özellikleri

| Kısayol | Ne yapar |
|---|---|
| ⌥⌘G | Sekmeyi yeni gruba ekle (sekmeye sağ tıklayınca da) |
| ⌘K | Komut paleti: sekme, komut, yer işareti, yerel sunucu, profil |
| ⌥⌘I | Web Denetçisi |
| ⌥⌘R | Ekran boyutları (telefon, tablet, masaüstü yan yana) |
| ⇧⌘R | Önbelleksiz yenile |
| ⇧⌘N | Geçici pencere |
| ⌘F, ⌘G | Sayfada bul |
| ⌘+, ⌘−, ⌘0 | Yakınlaştırma (site başına) |

## Sayfa araçları

| Kısayol | Ne yapar |
|---|---|
| ⇧⌘S, ⌥⌘S | Ekran görüntüsü: tam sayfa, seçilen öğe |
| ⇧⌘D | Sayfaları karart |
| ⌘Y | Geçmiş (`wox://gecmis`) |
| ⌥⌘L | İndirilenler (`wox://indirilenler`) |

Renk seçici, yazı tipi bilgisi, cetvel, QR kod, kopyalama izni, form doldurma ve reklam engelleme Araçlar menüsündedir.

## Dosyalar

| Dosya | Görevi |
|---|---|
| `Browser.swift` | Sekme listesi, oturum, uyutma zamanlayıcısı |
| `Profiles.swift` | Profiller, pencereleri ve ayrı depoları |
| `AppSettings.swift`, `SettingsView.swift` | Ayarlar ve ayarlar penceresi |
| `Tab.swift` | Tek sekme: yükleme, uyutma kararı |
| `TabDelegate.swift` | WebKit olayları, yeni pencere, sayfa uyarıları |
| `PageWatch.swift` | Doldurulmuş formları izleyen betik |
| `BookmarkImport.swift` | HTML yer işareti okuyucu |
| `LocalServers.swift` | Çalışan yerel sunucuları bulur |
| `DeviceStage.swift` | Ekran boyutu görünümü |
| `SiteTools.swift` | Ortam şeridi, site verisi silme, geliştirici menüsü |
| `CommandPalette.swift` | ⌘K paleti |
| `HistoryStore.swift` | Gezinme geçmişi (SQLite) |
| `Downloads.swift`, `DownloadViews.swift` | İndirmeler ve listesi |
| `LibraryView.swift`, `SiteStorage.swift` | Geçmiş, indirilenler, çerez ve yerel depo pencereleri |
| `JSONViewer.swift` | JSON ağacı |
| `ContentBlocker.swift` | Reklam ve izleyici engelleme kuralları |
| `DarkPages.swift` | Sayfa karartma |
| `PageTools.swift`, `PageOverlay.swift`, `Screenshot.swift`, `FormFiller.swift` | Araçlar menüsü |
| `InternalPage.swift` | Sekmede açılan kendi sayfalarımız ve ayarlar menüsü |
| `Support/ikon/` | Logonun çizimi; değişince `olustur.sh` çalıştırılır |
| `TabGroups.swift` | Sekme grupları: kurallar, şerit yerleşimi, başlık ve menüler |
| `ErrorPage.swift` | Açılamayan sayfaların açıklamalı ekranı |
| `SiteSecurity.swift` | Kilit, sertifika okuma ve site bilgisi penceresi |
| `DomainLookup.swift`, `LookupPage.swift` | `wox://sorgu`: alt alan adları, DNS (dig), yönlendirme (curl), WHOIS (whois, olmazsa RDAP) |
| `Subdomains.swift` | Alt alan adı bulucu ve Cloudflare kontrolü |
| `CopyUnlock.swift` | Kopyalamayı engelleyen sitelerde engeli kaldırır |
| `QRCode.swift` | Sayfanın QR kodu (PNG, SVG) |
| `BookmarkDrag.swift` | Yer işaretlerini sürükleme ve klasör listesi |
| `StartPage.swift`, `StartDesign.swift` | Yeni sekme sayfası, favori kartları ve tasarım kutusu |
| `AboutView.swift` | Hakkında penceresi |
