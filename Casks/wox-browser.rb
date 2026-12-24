cask "wox-browser" do
  version "1.1.0"
  sha256 "b5805392751789df90320b4a9ef5080d8bb3383a14091dbd1f6fa204a03a7625"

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
