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
  exec swift test --scratch-path .build-test
fi

swift build -c release
app=dist/WoxBrowser.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/WoxBrowser" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
codesign --force --sign - "$app"
echo "Hazır: $app"
if [[ "${1:-}" == run ]]; then open "$app"; fi
