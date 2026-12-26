#!/bin/bash
# WoxBrowser'ı derler ve dist/WoxBrowser.app üretir.
#   ./build.sh        derle
#   ./build.sh run    derle ve aç
#   ./build.sh test   testleri çalıştır
#   ./build.sh dmg    Apple silicon ve Intel için derleyip dist/WoxBrowser.dmg üretir
set -euo pipefail
cd "$(dirname "$0")"

# SwiftUI tam Xcode ister; sistem ayarına dokunmadan yalnızca burada seçiyoruz.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == *CommandLineTools* ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if [[ "${1:-}" == test ]]; then
  # Yarıda kesilen tur da başarılı çıkış kodu verebiliyor; özet satırını arıyoruz.
  check() { tee /dev/stderr | grep -q "Test run with .* passed"; }
  swift test --scratch-path .build-test ${WOX_TEST_FLAGS:-} 2>&1 | check
  # Pencereli testlerde kapanan pencere turu ara sıra yarıda kesiyor: yalnızca o zaman yinelenir, kalan test yinelenmez.
  dialog() {
    local out
    for _ in 1 2 3 4 5 6 7 8; do
      out=$(WOX_DIALOG=1 swift test --scratch-path .build-test --skip-build --filter "$1" 2>&1) || true
      if grep -q "Test run with .* passed" <<<"$out"; then echo "✔ $1"; return 0; fi
      if grep -q "✘" <<<"$out"; then break; fi
    done
    echo "$out"
    return 1
  }
  for t in editorDialog addPageDialog draggingOutOpensWindow; do dialog "$t"; done
  exit
fi

options=(-c release)
if [[ "${1:-}" == dmg ]]; then options+=(--arch arm64 --arch x86_64 --scratch-path .build-universal); fi
swift build "${options[@]}"
app=dist/WoxBrowser.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${options[@]}" --show-bin-path)/WoxBrowser" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/AppIcon.icns Support/Assets.car "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Hazır: $app"
if [[ "${1:-}" == run ]]; then open "$app"; fi
if [[ "${1:-}" == dmg ]]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  ditto "$app" "$t/WoxBrowser.app"
  ln -s /Applications "$t/Applications"
  # Disk aracı bazen kısa süre meşgul oluyor.
  for i in 1 2 3; do
    hdiutil create -quiet -volname WoxBrowser -srcfolder "$t" -fs HFS+ -format UDZO -ov dist/WoxBrowser.dmg && break
    [[ $i == 3 ]] && exit 1
    sleep 3
  done
  echo "Hazır: dist/WoxBrowser.dmg"
fi
