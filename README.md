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

| Dosya | Görevi |
|---|---|
| `Browser.swift` | Sekme listesi, oturum, uyutma zamanlayıcısı |
| `Profiles.swift` | Profiller, pencereleri ve ayrı depoları |
| `AppSettings.swift`, `SettingsView.swift` | Ayarlar ve ayarlar penceresi |
| `Tab.swift` | Tek sekme: yükleme, uyutma kararı |
| `TabDelegate.swift` | WebKit olayları, yeni pencere, sayfa uyarıları |
| `PageWatch.swift` | Doldurulmuş formları izleyen betik |
| `BookmarkImport.swift` | HTML yer işareti okuyucu |
