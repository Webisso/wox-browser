cask "wox-browser" do
  version "1.0.0"
  sha256 "d7006f8cbaa8e577b0e2a4d5ec064991b4fa4743f0fb6d2697abab19eb1bce4a"

  url "https://github.com/Webisso/wox-browser/releases/download/v#{version}/WoxBrowser.dmg"
  name "WoxBrowser"
  desc "Lightweight web browser with built-in developer tools"
  homepage "https://github.com/Webisso/wox-browser"

  auto_updates true
  depends_on macos: :tahoe

  app "WoxBrowser.app"

  zap trash: [
    "~/Library/Application Support/WoxBrowser",
    "~/Library/Caches/local.woxbrowser",
    "~/Library/HTTPStorages/local.woxbrowser",
    "~/Library/Preferences/local.woxbrowser.plist",
    "~/Library/WebKit/local.woxbrowser",
  ]

  caveats <<~TEXT
    WoxBrowser henüz Apple tarafından onaylanmadığı için ilk açılışta engellenir.
    Sistem Ayarları > Gizlilik ve Güvenlik bölümünden "Yine de Aç"a bas.
  TEXT
end
