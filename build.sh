#!/bin/bash
# WoxBrowser'ı derler ve dist/WoxBrowser.app üretir.
#   ./build.sh        derle
#   ./build.sh run    derle ve aç
#   ./build.sh test   testleri çalıştır
#   ./build.sh dmg    Apple silicon ve Intel için derleyip dist/WoxBrowser.dmg üretir
#   ./build.sh release   aynısını Developer ID ile imzalar ve Apple'a onaylatır (sertifika ve "wox-notary" kaydı ister)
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
  WOX_ALONE=1 swift test --scratch-path .build-test --skip-build --filter droppingOpensNew 2>&1 | check
  for t in editorDialog addPageDialog draggingOutOpensWindow; do dialog "$t"; done
  exit
fi

# Yayınlanan sürümün imzası. Updater.swift yalnızca bu ekibin imzasını kabul eder.
identity="Developer ID Application: Webisso LLC (7G26V976NQ)"
notary=wox-notary
case "${1:-}" in dmg|release) package=1 ;; *) package= ;; esac

if [[ "${1:-}" == release ]]; then
  # Uzun derlemeden önce: ikisi de yerinde mi?
  security find-identity -v -p codesigning | grep -F "$identity" >/dev/null || { echo "Sertifika bulunamadı: $identity"; exit 1; }
  xcrun notarytool history --keychain-profile "$notary" >/dev/null || { echo "Apple onay servisine girilemedi: $notary"; exit 1; }
fi
# Apple'a gönderir, sonucu bekler, onayı dosyaya iliştirir: notarize <gönderilecek> <iliştirilecek>
notarize() {
  local out id
  out=$(xcrun notarytool submit "$1" --keychain-profile "$notary" --wait --timeout 20m --output-format json) || true
  id=$(plutil -extract id raw - <<<"$out" 2>/dev/null) || true
  if [[ "$(plutil -extract status raw - <<<"$out" 2>/dev/null)" != Accepted ]]; then
    echo "Apple onaylamadı: $out"
    [[ -z "$id" ]] || xcrun notarytool log "$id" --keychain-profile "$notary" || true
    exit 1
  fi
  xcrun stapler staple -q "$2"
}

options=(-c release)
if [[ -n "$package" ]]; then options+=(--arch arm64 --arch x86_64 --scratch-path .build-universal); fi
swift build "${options[@]}"
app=dist/WoxBrowser.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${options[@]}" --show-bin-path)/WoxBrowser" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/AppIcon.icns Support/Assets.car "$app/Contents/Resources/"
if [[ "${1:-}" == release ]]; then
  codesign --force --options runtime --timestamp --entitlements Support/WoxBrowser.entitlements --sign "$identity" "$app"
  z=$(mktemp -d)
  ditto -c -k --keepParent "$app" "$z/WoxBrowser.zip"
  notarize "$z/WoxBrowser.zip" "$app"
  rm -rf "$z"
else
  codesign --force --sign - "$app"
fi
echo "Hazır: $app"
if [[ "${1:-}" == run ]]; then open "$app"; fi
if [[ -n "$package" ]]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  ditto "$app" "$t/WoxBrowser.app"
  ln -s /Applications "$t/Applications"
  # Disk aracı bazen kısa süre meşgul oluyor.
  for i in 1 2 3; do
    hdiutil create -quiet -volname WoxBrowser -srcfolder "$t" -fs HFS+ -format UDZO -ov dist/WoxBrowser.dmg && break
    [[ $i == 3 ]] && exit 1
    sleep 3
  done
  if [[ "${1:-}" == release ]]; then
    codesign --force --timestamp --sign "$identity" dist/WoxBrowser.dmg
    notarize dist/WoxBrowser.dmg dist/WoxBrowser.dmg
    # İndirenin Mac'inin yapacağı denetim.
    spctl --assess --type execute "$app"
    spctl --assess --type open --context context:primary-signature dist/WoxBrowser.dmg
  fi
  echo "Hazır: dist/WoxBrowser.dmg"
fi
