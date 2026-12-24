#!/bin/bash
# WoxBrowser'ı derler ve dist/WoxBrowser.app üretir.
#   ./build.sh        derle
#   ./build.sh run    derle ve aç
#   ./build.sh test   testleri çalıştır
set -euo pipefail
cd "$(dirname "$0")"

# SwiftUI tam Xcode ister; sistem ayarına dokunmadan yalnızca burada seçiyoruz.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == *CommandLineTools* ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if [[ "${1:-}" == test ]]; then
  # Yarıda kesilen tur da başarılı çıkış kodu verebiliyor; özet satırını arıyoruz.
  check() { tee /dev/stderr | grep -q "Test run with .* passed"; }
  swift test --scratch-path .build-test 2>&1 | check
  WOX_DIALOG=1 swift test --scratch-path .build-test --skip-build --filter editorDialog 2>&1 | check
  exit
fi

swift build -c release
app=dist/WoxBrowser.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/WoxBrowser" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/AppIcon.icns Support/Assets.car "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Hazır: $app"
if [[ "${1:-}" == run ]]; then open "$app"; fi
