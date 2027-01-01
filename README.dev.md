# WoxBrowser · Geliştiriciler için

[![Sürüm](https://img.shields.io/github/v/release/Webisso/wox-browser?label=s%C3%BCr%C3%BCm&color=F26B3A)](https://github.com/Webisso/wox-browser/releases/latest)
[![Derleme](https://github.com/Webisso/wox-browser/actions/workflows/build.yml/badge.svg)](https://github.com/Webisso/wox-browser/actions/workflows/build.yml)
[![Sürüm derlemesi](https://github.com/Webisso/wox-browser/actions/workflows/release.yml/badge.svg)](https://github.com/Webisso/wox-browser/actions/workflows/release.yml)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](Package.swift)
[![macOS](https://img.shields.io/badge/macOS-26%2B-1E293B?logo=apple)](Package.swift)
[![Conventional Commits](https://img.shields.io/badge/Conventional%20Commits-1.0.0-FE5196?logo=conventionalcommits&logoColor=white)](https://www.conventionalcommits.org/tr/)

Uygulamayı kullanmak istiyorsan [README.md](README.md) sana göre.

Swift, SwiftUI (gerektiği yerde AppKit) ve sistemdeki WebKit. Harici bağımlılık yok.

## Başlangıç

Xcode 26 veya üstü gerekir.

```bash
git clone git@github.com:Webisso/wox-browser.git
cd wox-browser
./build.sh run
```

| Komut | Ne yapar |
|---|---|
| `./build.sh` | `dist/WoxBrowser.app` üretir |
| `./build.sh run` | Derler ve açar |
| `./build.sh test` | Bütün testler |
| `WOX_MYSQL=3306 ./build.sh test` | Veritabanı testlerini de gerçek bir MySQL sunucusunda çalıştırır (kullanıcıları ve örnek veriyi `Tests/sql-test.sql` kurar) |
| `./build.sh dmg` | Apple silicon ve Intel için `dist/WoxBrowser.dmg` |
| `./build.sh release` | Aynısını Developer ID ile imzalar ve Apple'a onaylatır |

Xcode'da çalışmak için `Package.swift` dosyasını aç.

Kendi tarayıcı verine dokunmadan denemek için:

```bash
open -n dist/WoxBrowser.app --args -dataDir /tmp/wox-deneme
```

## Veriler nerede?

- `sifre-anahtari` silinirse kayıtlı şifreler bir daha açılamaz; dosya yalnızca oluşturulduğu Mac'in çipinde işe yarar
- `~/Library/Application Support/WoxBrowser`: `ayarlar.json`, `profiller.json` ve her profil için `profiller/<kimlik>/`
- `~/Applications/<site>.app`: yüklü siteler. Her biri tarayıcının ad-hoc imzalı bir kopyasıdır, `Info.plist`'indeki `WoxWebApp` hangi site olduğunu söyler. Çerezleri kendi paket kimliğiyle ayrı durur; tarayıcı sürümü değişince açılışta yenilenirler
- `~/Library/WebKit/local.woxbrowser`: sitelerin çerezleri ve verileri, her profil için ayrı

## Katkı

1. `main`'den bir dal aç.
2. Değişikliğin için test yaz, `./build.sh test` geçsin. Bir kez `git config core.hooksPath .githooks` çalıştırırsan testler her `git push` öncesinde kendiliğinden çalışır; kalan varsa gönderim durur.
3. Commit mesajlarında [Conventional Commits](https://www.conventionalcommits.org/tr/) kullan:

| Ön ek | Ne zaman |
|---|---|
| `feat:` | Yeni özellik |
| `fix:` | Hata düzeltmesi |
| `docs:` | Yalnızca belge |
| `refactor:`, `test:` | Davranışı değiştirmeyen kod, testler |
| `build:`, `ci:`, `chore:` | Derleme, otomasyon, bakım |

## Yeni sürüm çıkarma

1. `CHANGELOG.md`'ye `## 1.1.0` başlığıyla notları yaz.
2. Çalıştır:

```bash
./scripts/release.sh 1.1.0
```

Betik testleri çalıştırır, sürüm numarasını yazar, `v1.1.0` etiketini gönderir. Gerisini [GitHub Actions](.github/workflows/release.yml) yapar: DMG'yi derler, imzalar, Apple'a onaylatır, sürüm sayfasını açar ve [Homebrew tarifini](Casks/wox-browser.rb) günceller.

### İmza ve Apple onayı

Sürüm ve `main` derlemesi kendi Mac'imizde çalışır; gizli hiçbir şey GitHub'da durmaz. `release.sh` işi bitirmek için runner'ı kendisi açar; bekleyen başka iş kaldıysa `./scripts/runner.sh`. Runner sürekli açık bırakılmaz: depo herkese açık, başkasının çekme isteği bu Mac'te kod çalıştırabilir. O Mac'te bir kez gerekenler:

- Anahtar Zinciri'nde `Developer ID Application: Webisso LLC (7G26V976NQ)` sertifikası ve özel anahtarı
- Onay servisi girişi: `xcrun notarytool store-credentials wox-notary --team-id 7G26V976NQ`

Sıkı çalışma modunun (hardened runtime) izinleri `Support/WoxBrowser.entitlements` dosyasındadır. Ekip değişirse `Updater.requirement` de değişmeli, eski sürümler yeni imzayı kabul etmez. Paket kimliği `local.woxbrowser` değişmemeli: güncelleme ve site oturumları ona bağlı.

## Güncelleme nasıl çalışır?

`Updater.swift` GitHub'daki son sürüme bakar. Kurulumda sırasıyla:

1. DMG'yi indirir, SHA-256 özetini GitHub'ın bildirdiğiyle karşılaştırır.
2. Paket kimliğini, sürümünü ve imzasının Webisso LLC'ye ait olduğunu denetler.
3. Yeni uygulamayı eskisinin yerine tek adımda koyar ve yeniden açar.

Bir adım tutmazsa eski sürüme dokunulmaz. 1.4.0 ve öncesi imzanın sahibine bakmaz; onlar için güven, bu depoya kimin yazabildiğine dayanır. Depoya erişimi olan hesaplarda iki adımlı doğrulama açık olsun.

## Dosyalar

| Dosya | Görevi |
|---|---|
| `Browser.swift` | Sekme listesi, oturum, uyutma zamanlayıcısı |
| `Profiles.swift` | Profiller, pencereleri ve ayrı depoları |
| `AppSettings.swift`, `SettingsView.swift` | Ayarlar ve ayarlar penceresi |
| `BackupFile.swift` | Şifreli yedek dosyası (`.woxyedek`): Apple Encrypted Archive, parola |
| `Backup.swift`, `BackupSettings.swift` | Yedeğin bölümleri, dışa ve içe aktarma; Ayarlar › Yedekleme |
| `PasswordLock.swift`, `PasswordStore.swift` | Şifrelerin çipteki anahtarı ve ortak kilidi; profil başına `sifreler.json`, CSV okuma |
| `PasswordForms.swift`, `PasswordAssist.swift` | Giriş formunu tanıyan betik; sekme başına öneri listesi ve kaydetme sorusu |
| `PasswordViews.swift` | Öneri listesi, kaydetme bildirimi, `wox://sifreler` |
| `TerminalScreen.swift`, `TerminalView.swift` | Terminal: xterm dizilerini işleyen ekran; çizim, klavye, fare, seçim |
| `PseudoTerminal.swift`, `SSHSession.swift` | Sanal terminalde `/usr/bin/ssh`; soruların ve şifrenin `SSH_ASKPASS` ile iletilmesi |
| `SSHStore.swift`, `SSHViews.swift` | Profil başına `ssh.json`; araç çubuğu listesi, `wox://ssh`, terminal sekmesi |
| `MySQLProtocol.swift`, `MySQLConnection.swift` | MySQL/MariaDB istemcisi: el sıkışma, TLS, kimlik doğrulama (native, caching_sha2, sha256), sorgu, çoklu sonuç, durdurma |
| `SQLText.swift` | Ad ve değer tırnaklama, süzme koşulları, cümle ayırıcı, CSV okuyucu, düzenlemelerin SQL karşılığı |
| `SQLStore.swift`, `SQLSession.swift` | Profil başına `sql.json` (sunucular, kayıtlı sorgular); bağlantı, SSH tüneli, veritabanı ve tablo listesi, açık bölmeler |
| `SQLPanes.swift`, `SQLTransfer.swift` | Tablo bölmesi (sayfa, sıra, süzme, bekleyen değişiklikler) ve sorgu bölmesi; CSV, JSON, SQL dışa ve içe aktarma |
| `SQLGrid.swift`, `SQLEditor.swift` | Veri tablosu (`NSTableView`, yerinde düzenleme) ve SQL düzenleyicisi (renklendirme, tamamlama) |
| `SQLViews.swift`, `SQLWorkspace.swift` | Araç çubuğu listesi, `wox://sql`, sunucu düzenleme; bağlantı sekmesi: kenar çubuğu, bölmeler, pencereler |
| `DefaultBrowser.swift` | Varsayılan tarayıcı olma; bağlantılar `ProfileManager.openFromOutside` ile açılır |
| `AppLinks.swift` | Sitelerin Mac uygulamalarını açması (`slack://` gibi): soru, site başına izin |
| `WebApp.swift` | Uygulama olarak yüklenen site: manifest okuma, `beforeinstallprompt`, `display-mode` |
| `WebAppStore.swift` | Site uygulamalarını (`~/Applications`) oluşturma, imzalama, güncelleme, kaldırma; simge, düğme ve ayarlar |
| `WebAppMode.swift` | Programın girişi; yüklenmiş bir sitenin `.app`'i olarak açılınca tarayıcı yerine tek siteli pencere |
| `Passkeys.swift` | Apple izni yokken passkey desteğini sayfalardan gizler |
| `Tab.swift` | Tek sekme: yükleme, uyutma kararı |
| `TabDelegate.swift` | WebKit olayları, yeni pencere, sayfa uyarıları |
| `PageWatch.swift` | Doldurulmuş formları izleyen betik |
| `BookmarkImport.swift` | HTML yer işareti okuyucu ve yazıcı |
| `BookmarksPage.swift` | `wox://yer-isaretleri`: yer işareti yöneticisi |
| `ProfilePhoto.swift` | Profil fotoğrafı ve baş harfler; hazır fotoğraflar macOS'in kendi resimleridir |
| `LocalServers.swift` | Çalışan yerel sunucuları bulur |
| `DeviceStage.swift` | Ekran boyutu görünümü |
| `SiteTools.swift` | Ortam şeridi, site verisi silme, geliştirici menüsü |
| `CommandPalette.swift` | ⌘K paleti |
| `HistoryStore.swift` | Gezinme geçmişi (SQLite) |
| `Downloads.swift`, `DownloadViews.swift` | İndirmeler ve listesi |
| `FileDrag.swift` | İndirilen dosyayı sayfaya, şeride ya da başka uygulamaya sürükleme |
| `AddressField.swift`, `AddressSuggestions.swift` | Adres çubuğu ve altındaki öneriler |
| `LocalFile.swift` | Yerel dosyaların sekmede gösterimi (WebKit, düz metin ya da Hızlı Bakış); dosya, bağlantı ve yazıyı şeride bırakma |
| `TypingAid.swift` | Otomatik düzeltme ayarı |
| `LibraryView.swift`, `SiteStorage.swift` | Geçmiş, indirilenler, çerez ve yerel depo pencereleri |
| `JSONViewer.swift` | JSON ağacı |
| `ContentBlocker.swift` | Reklam ve izleyici engelleme kuralları |
| `DarkPages.swift` | Sayfa karartma |
| `PageTools.swift`, `PageOverlay.swift`, `Screenshot.swift`, `FormFiller.swift` | Araçlar menüsü |
| `InternalPage.swift` | Sekmede açılan kendi sayfalarımız ve ayarlar menüsü |
| `Support/ikon/` | Logonun çizimi; değişince `olustur.sh` çalıştırılır |
| `ClosedTabs.swift` | Son kapanan sekme, grup ve pencereler (⇧⌘T); yalnızca bellekte |
| `TabGroups.swift` | Sekme grupları: kurallar, şerit yerleşimi, başlık ve menüler |
| `ErrorPage.swift` | Açılamayan sayfaların açıklamalı ekranı |
| `SiteSecurity.swift` | Kilit, sertifika okuma ve site bilgisi penceresi |
| `DomainLookup.swift`, `LookupPage.swift` | `wox://sorgu`: alt alan adları, DNS (dig), yönlendirme (curl), WHOIS (whois, olmazsa RDAP) |
| `DomainSearch.swift`, `DomainSearchPage.swift` | `wox://domain`: boş alan adı arama (RDAP, olmayan uzantılarda WHOIS) |
| `Subdomains.swift` | Alt alan adı bulucu ve Cloudflare kontrolü |
| `StyleIf.swift` | CSS `if()` desteği; WebKit kendisi destekleyince kendiliğinden devre dışı kalır |
| `CopyUnlock.swift` | Kopyalamayı engelleyen sitelerde engeli kaldırır |
| `QRCode.swift` | Sayfanın QR kodu (PNG, SVG) |
| `BookmarkDrag.swift` | Yer işaretlerini sürükleme ve klasör listesi |
| `StartPage.swift`, `StartDesign.swift` | Yeni sekme sayfası, favori kartları ve tasarım kutusu |
| `Widgets.swift`, `WidgetSettings.swift` | Yeni sekme widget'ları ve ayarları |
| `WidgetData.swift` | Kurlar (TCMB XML, saatte en çok bir) ve hava durumu (Open-Meteo, yarım saatte bir) |
| `ClaudeAPI.swift` | Claude API istemcisi: modeller ve akışlı yanıt |
| `ClaudeAccount.swift`, `ClaudeSettings.swift` | API anahtarları (Anahtar Zinciri) ve ayarları |
| `ChatStore.swift`, `ChatView.swift`, `Markdown.swift` | Sohbetler, yan panel, `wox://sohbet` ve biçimli metin |
| `MainMenu.swift` | Dişli menüsü ve içindeki − %100 + satırı |
| `PageSpeed.swift` | Sayfa hızı paneli: PageSpeed Insights (Lighthouse) |
| `IconMenu.swift` | Simgeleri görünen menüler (macOS 27 simgeleri kendiliğinden gizler) |
| `SpeedTest.swift`, `NetworkInfo.swift`, `SpeedView.swift` | Hız testi paneli: Cloudflare ile ölçüm, IP ve yerel ağ bilgileri |
| `WiroModels.swift` | Görsel modelleri, ayarları ve liste fiyatları; modelin `https://wiro.ai/models/<yol>/llms-full.txt` şemasıyla aynı olmalı |
| `WiroAPI.swift`, `WiroAccount.swift`, `WiroSettings.swift` | Wiro istemcisi (imzalı istek, iş takibi, güncel fiyat), anahtarları ve ayarları |
| `ImageStore.swift`, `ImageView.swift` | Profil başına `gorseller/`; yan panel, `wox://gorsel` ve önce/sonra karşılaştırması |
| `AboutView.swift` | Hakkında penceresi |
| `Updater.swift`, `UpdateView.swift` | Uygulama içi güncelleme ve pencereleri |
| `scripts/`, `.github/`, `Casks/` | Sürüm çıkarma, otomasyon ve Homebrew tarifi |
