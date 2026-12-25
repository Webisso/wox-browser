cask "wox-browser" do
  version "1.3.0"
  sha256 "eee91a480f98d54105a392aef48311029b1eaf4b928315b5a3737f79f0c4b17b"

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
