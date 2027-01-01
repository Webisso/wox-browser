# Değişiklikler

Bu dosyadaki her bölüm, o sürümün GitHub sayfasında ve uygulamadaki güncelleme penceresinde gösterilir.

## 1.8.0

### Yeni
- Veritabanı yönetimi: sağ üstteki silindir simgesinden MySQL ve MariaDB sunucularını kaydet, tek tıkla bağlan. Her bağlantı kendi sekmesinde açılır; kayıtlı bir SSH sunucun üzerinden tünelle de bağlanabilirsin
- Tabloları gez: veri sayfa sayfa gelir, başlığa tıklayınca sıralanır. "Süz" ile koşul ekle ya da kendi SQL koşulunu yaz
- Verileri düzenle: hücreye çift tıkla, satır ekle ya da sil. Değişiklikler önce işaretlenir, "Uygula" deyince hepsi birlikte yazılır; biri tutmazsa hiçbiri uygulanmaz
- SQL sorgusu yaz: renklendirme, tablo ve sütun adı tamamlama, ⌘↩ ile çalıştır. Sorgularını kaydet, sonra soldan tek tıkla aç
- Dışa ve içe aktar: tablo, süzülmüş satırlar ya da sorgu sonucu CSV, JSON veya SQL olarak; veritabanının tamamı tek SQL dosyası olarak. CSV, JSON ve SQL dosyaları içe alınır
- Sütunlar, indeksler, ilişkiler ve tablonun `CREATE` cümlesi ayrı bölümlerde görünür

### Bilmen gerekenler
- Şimdilik yalnızca MySQL ve MariaDB. Tablo tasarlama ekranı yok; `CREATE` ve `ALTER` sorgu sekmesinden yazılır
- Veritabanı şifreleri site şifrelerin gibi şifreli durur ve yedeğe girer; istersen kaydetmez, bağlanırken yazarsın

## 1.7.2

### Yeni
- Yer işareti klasörüne sağ tıklayınca "Tümünü Yeni Sekmelerde Aç": klasördeki bütün adresler, alt klasörlerdekilerle birlikte, sırasıyla arka planda açılır. 15'ten fazla adres varsa önce sorar

## 1.7.1

### Düzeltildi
- VPN açılıp kapanınca açık siteler eski bağlantıdan devam ediyor, gerçek IP adresini görebiliyordu. Artık VPN'i açtıktan birkaç saniye sonra sayfayı yenilemek yeter; oturumların açık kalır

### Bilmen gerekenler
- Süren indirme varsa siteler VPN'e indirme bitince geçer

## 1.7.0

### Yeni
- Siteleri uygulama olarak yükle: adres çubuğundaki yükle düğmesine ya da dişli › Uygulamalar'a bas. Site kendi penceresinde, kendi Dock simgesiyle açılır; Spotlight'ta da bulunur. Sitelerin kendi "Yükle" düğmeleri de çalışır
- Siteler Mac'indeki uygulamaları açabilir: giriş yapınca uygulamaya dönen sayfalarda WoxBrowser önce sorar. İstersen o site için bir daha sormaz
- Ayarlar › Uygulamalar: yüklü siteleri aç ya da kaldır, uygulama açma izinlerini geri al

### Bilmen gerekenler
- Yüklenen sitenin oturumu tarayıcıdan ayrıdır. Çerezlerin kopyalanır, yine de bazı sitelerde yeniden giriş gerekebilir
- Yüklenen siteler bildirim gönderemez

## 1.6.1

### Yeni
- Adres kutusundaki yazıyı seçip sekme şeridine sürükle: adresse yeni sekmede açılır, değilse aranır. Sayfadaki bağlantı ve yazılar da sürüklenebilir
- Adres kutusuna yazılan dosya yolu (`/Users/…/belge.pdf`, `~/belge.pdf`) aranmaz, dosyanın kendisi açılır

### Düzeltilenler
- Yeni sekmeye yazdığın yazı, başka sekmeye geçip dönünce artık silinmiyor
- Birden çok pencere açıkken ⌘1, ⌘2, ⌘3 ve menüdeki diğer kısayollar son tıkladığın pencerede çalışır
- Google Play Console gibi sitelerde açılan pencerelerin zemini saydam kalıp yazıları alttaki sayfaya karışmıyor

## 1.6.0

### Yeni
- Yedekleme: Ayarlar › Yedekleme'den verilerini tek dosyaya aktar, istediğin zaman ya da başka bir Mac'te geri yükle
- Neyin yedekleneceğini sen seçersin: ayarlar ve API anahtarları; her profil için sekmeler, yer işaretleri, geçmiş, kayıtlı şifreler, site oturumları, SSH sunucuları, sohbetler ve görseller
- Yedek, belirlediğin parolayla şifrelenir. Şifre, oturum ya da anahtar aktarılırken Touch ID veya Mac parolan sorulur. Parolayı unutursan yedek açılamaz
- Geri yüklerken her profili yeni profil olarak ekleyebilir ya da mevcut birinin yerine koyabilirsin; değişen eski dosyalar Çöp Sepeti'ne taşınır
- İndirilen dosyayı bildirimden ya da indirilenler listesinden sürükle: sitelerdeki yükleme alanlarına, sekme şeridine, masaüstüne ya da başka uygulamalara bırakabilirsin

### Bilmen gerekenler
- SSH özel anahtar dosyaları ve indirdiğin dosyaların kendileri yedeğe girmez. Bazı sitelerde yeniden giriş yapman gerekebilir

## 1.5.1

### Yeni
- WoxBrowser'ı Mac'in varsayılan tarayıcısı yapabilirsin: Ayarlar › Genel › Varsayılan Yap. Mail, Mesajlar ve diğer uygulamalarda tıkladığın bağlantılar burada açılır
- ⇧⌘T son kapanan sekmeyi eski yerinde, geri/ileri geçmişiyle yeniden açar; bastıkça öncekiler gelir. Kapanan sekme grupları ve pencereler de geri açılır
- İnternet hız testi: sihirli değneğin solundaki göstergeye tıkla. İndirme, yükleme ve gecikmenin yanında genel IP, yerel IP, sağlayıcı, modem, DNS, VPN ve Wi-Fi bilgilerini de gösterir
- SSH artık sayfanın yanındaki panelde de açılabilir. Varsayılan yeri Ayarlar › Geliştirici'den seç ya da sunucuya sağ tıkla
- Çekiç menüsünde Sayfa Hızı: sitenin mobil ve masaüstü Lighthouse puanı
- Yapay zekâ ile görsel üretme ve düzenleme: sağ üstteki resim simgesi ya da ⇧⌘A. Nano Banana 2 ve Seedream 5.5 arasında geçiş yapabilir, her modelin bütün ayarlarını değiştirebilirsin
- Düzenlenecek ya da referans görselleri seç, sürükle veya panodan yapıştır. Öncesini ve sonrasını kaydırarak karşılaştır, sonucu indir ya da üzerinde çalışmaya devam et
- Tahmini ücret üretmeden önce, hesaptan düşen gerçek ücret sonuçla birlikte yazar
- Ayarlar › Görsel AI: Wiro API key ve secret key'ini dene ve kaydet, istersen profile özel anahtar gir

### Değişenler
- Üst çubuktaki ve menü çubuğundaki menülerin maddelerine simgeler eklendi
- Dişli menüsünde yakınlaştırma tek satırda: − ve + ile menü kapanmadan ayarla
- Claude paneli yeniden açılınca yeni sohbetle başlar; öncekiler geçmiş listesinde
- Profil rozeti üst çubuğun en sağına taşındı

## 1.5.0

### Yeni
- SSH: sağ üstteki terminal simgesinden sunucularına tek tıkla bağlan. Terminal sekmede açılır; vim, htop gibi tam ekran programlar da çalışır
- Her profilin sunucu listesi ayrıdır. Sunucuya ad, port, kullanıcı, şifre ya da özel anahtar dosyası ve bağlanınca çalışacak bir komut verebilirsin
- Sunucu şifreleri, site şifreleriyle aynı biçimde şifreli durur. Yeni bir sunucuya ilk bağlanışta parmak izi gösterilip onayın istenir
- Şifre kaydetme: bir siteye giriş yapınca şifreyi kaydetmek isteyip istemediğin sorulur, şifre değişince güncellemeyi önerir
- Giriş kutusuna tıklayınca o sitedeki kayıtlı hesapların listelenir; seçtiğin hesap doldurulur. Sen seçmeden hiçbir şey doldurulmaz
- Şifreler sayfası (`wox://sifreler`): ara, göster, kopyala, düzenle, sil
- Chrome, Safari ve Firefox'tan dışa aktarılan şifre dosyasını (CSV) içe aktarma
- Şifreler yalnızca bu Mac'te, güvenlik çipine bağlı olarak şifreli durur. İlk kullanımda Touch ID ya da Mac parolan sorulur, Mac kilitlenince yeniden sorulur

### Değişenler
- WoxBrowser artık Webisso LLC adına imzalı ve Apple onaylı: ilk açılışta "Yine de Aç" adımı gerekmez
- Güncelleyici yalnızca bu imzayı taşıyan sürümü kurar
- Bu sürüme geçince macOS kamera, mikrofon ve klasör izinlerini bir kez daha sorabilir

## 1.4.0

### Yeni
- Adres çubuğuna ve yeni sekmedeki arama kutusuna tıklayınca öneriler: geçmişin, yer işaretlerin ve arama motorunun önerileri. Ok tuşlarıyla gez, Return ile aç. Arama önerileri Ayarlar › Genel'den kapatılabilir
- İndirme başlayınca ve bitince sayfanın sağ üstünde kayan bildirim; tıklayınca dosya açılır
- Dosyayı Finder'dan sekme şeridine bırakınca yeni sekmede açılır: metin, JSON, PDF, resim, Office belgesi ve diğerleri
- Yeni sekmenin sağ üstünde Gmail, Drive ve Meet bağlantıları; her biri tasarım kutusundan açılıp kapanır
- Ayarlar › Genel › Yazma: otomatik düzeltme ve tamamlama

### Değişenler
- İndirilen dosyaya bir kez tıklamak yeter ve dosya yeni sekmede açılır. Arşiv ve kurulum dosyaları kendi uygulamasında açılır
- Otomatik düzeltme artık kapalı gelir; yazdığın metin kendiliğinden değişmez
- Yer işareti ya da favori eklerken ad penceresi sayfanın adıyla dolu açılır (⌘D). Zaten ekli sayfada aynı pencere düzenlemek için açılır

## 1.3.0

### Yeni
- Boş alan adı bul (`wox://domain`): adı yaz, elliye yakın uzantıda ve benzer adlarda boş olanları gör. Geliştirici menüsünde

### Düzeltilenler
- Alan adı sorgusu, aynı anda çok sayıda sorgu yapılırken takılıp kalabiliyordu

## 1.2.0

### Yeni
- Yeni sekmede widget'lar: dörder çeşit saat, hava durumu, döviz ve takvim. Her birini Ayarlar › Widget'lar'dan aç, kapat ve ayarla; sayfada sürükleyerek sırala
- Döviz kurları Merkez Bankası'ndan gelir, ana para birimini sen seçersin
- Yer işareti yöneticisi (⌥⌘B): klasörler, arama, toplu taşıma ve silme
- Chrome'dan dışa aktarılan yer işaretlerini site ikonlarıyla içe aktar; zaten kayıtlı adresler atlanır. Dışa aktarma da var
- ⌘1–⌘8 ile o sıradaki, ⌘9 ile son sekmeye geç
- Profil fotoğrafı: hazır fotoğraflardan seç, kendin yükle ya da baş harflerini kullan
- Sekmeyi şeritten dışarı sürükleyince kendi penceresi açılır, sayfa yeniden yüklenmez. Sağ tık menüsünde de var: Yeni Pencereye Taşı
- Tek sekmeli pencereyi aynı profilin başka penceresinin şeridine bırakınca birleşir; açık pencereler sonraki açılışta geri gelir
- Pencere içinde pencere: Araçlar menüsünden ya da ⌥⌘P ile

### Değişenler
- Yeni sekme artık ⌘N ile açılır (önceden ⌘T)

### Düzeltmeler
- Ekran boyutları açıkken geri gidince sayfanın bazen yüklemede takılması
- Siteler, çalışmayan geçiş anahtarı (passkey) yerine parola gibi yolları önerir

## 1.1.0

### Claude ile sohbet
- Sağ üstteki yıldızlarla açılan yan panel (⌥⌘A) ve sekmede sohbet
- Model seçimi, eski sohbetler ve arama
- Ayarlar › Claude: API anahtarını dene ve kaydet, istersen profile özel anahtar gir

### Düzeltmeler
- macOS 26: engellenen portlarda boş sayfa yerine açıklama
- macOS 26: karanlık modda tam sayfa ekran görüntüsünün altı da koyu
- Ekran boyutlarında geri gidince bütün boyutların birlikte dönmesi

## 1.0.0

İlk yayın.

### Gezinme
- Sekmeler, sekme grupları ve oturumu geri getirme
- Kullanılmayan sekmeleri uyutma
- Birbirinden ayrı profiller ve geçici pencere
- Sürükleyerek düzenlenen yer işaretleri, Safari'den içe aktarma
- Renkleri ve kartları seçilebilen yeni sekme sayfası

### Araçlar
- Reklam ve izleyici engelleme, sayfa karartma
- Tam sayfa ekran görüntüsü, renk seçici, cetvel ve QR kod
- Kopyalamayı engelleyen sitelerde engeli kaldırma

### Geliştiriciler için
- Yerel sunucular, ekran boyutları ve JSON görünümü
- Alt alan adı, DNS, yönlendirme ve WHOIS sorgusu
- Sertifika bilgisi, çerez ve yerel depo yöneticisi

### Güncelleme
- Yeni sürüm açılışta sorulur ve uygulama içinden kurulur
