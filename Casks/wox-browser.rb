cask "wox-browser" do
  version "1.5.0"
  sha256 "54049bc8ca8657dc9a3023f55f6439827195e959707be8c3385bdeb810123944"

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
end
