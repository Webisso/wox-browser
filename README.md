# WoxBrowser

macOS için kişisel, hafif tarayıcı. Swift + SwiftUI + sistemdeki WebKit; harici bağımlılık yok.

```bash
./build.sh        # derler: dist/WoxBrowser.app
./build.sh run    # derler ve açar
./build.sh test   # testler
```

Xcode'da açmak için `Package.swift` dosyasını aç.

- **Veriler:** `~/Library/Application Support/WoxBrowser` (`oturum.json`, `yer-isaretleri.json`)
- **Uyutma süresi** (varsayılan 15 dakika): `defaults write local.woxbrowser sleepMinutes 30`, sonra uygulamayı yeniden aç
- **Deneme verisiyle açma:** `open dist/WoxBrowser.app --args -dataDir /bir/klasör -sleepMinutes 1`

| Dosya | Görevi |
|---|---|
| `Browser.swift` | Sekme listesi, oturum, uyutma zamanlayıcısı |
| `Tab.swift` | Tek sekme: yükleme, uyutma kararı |
| `TabDelegate.swift` | WebKit olayları, yeni pencere, sayfa uyarıları |
| `PageWatch.swift` | Doldurulmuş formları izleyen betik |
| `BookmarkImport.swift` | HTML yer işareti okuyucu |
