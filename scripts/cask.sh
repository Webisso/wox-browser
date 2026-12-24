#!/bin/bash
# Homebrew tarifini yazar: scripts/cask.sh <sürüm> <dmg'nin sha256 özeti>
set -euo pipefail
[[ "$1" =~ ^[0-9.]+$ && "$2" =~ ^[0-9a-f]{64}$ ]]
mkdir -p "$(dirname "$0")/../Casks"
cat > "$(dirname "$0")/../Casks/wox-browser.rb" <<EOF
cask "wox-browser" do
  version "$1"
  sha256 "$2"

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
EOF
