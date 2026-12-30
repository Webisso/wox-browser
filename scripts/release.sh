#!/bin/bash
# Yeni sürüm çıkarır: ./scripts/release.sh 1.1.0
# Önce CHANGELOG.md'ye "## 1.1.0" başlığıyla notları yaz. Etiket gönderilince GitHub Actions
# bu Mac'te (scripts/runner.sh) DMG'yi derler, imzalar, sürüm sayfasını açar ve Homebrew tarifini günceller.
set -euo pipefail
cd "$(dirname "$0")/.."
v="${1:-}"; plist=Support/Info.plist
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Kullanım: $0 1.2.3"; exit 1; }
[[ "$(git branch --show-current)" == main ]] || { echo "main dalında olmalısın"; exit 1; }
[[ -z "$(git status --porcelain -- ':!CHANGELOG.md')" ]] || { echo "Önce değişiklikleri kaydet"; exit 1; }
[[ -n "$(scripts/notes.sh "$v")" ]] || { echo "CHANGELOG.md içinde \"## $v\" bölümü yok"; exit 1; }
git fetch --quiet --tags origin
[[ -z "$(git tag -l "v$v")" ]] || { echo "v$v zaten var"; exit 1; }
git merge-base --is-ancestor origin/main HEAD || { echo "Önce git pull yap"; exit 1; }
./build.sh test

if [[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" != "$v" ]]; then
  build=$(( $(plutil -extract CFBundleVersion raw "$plist") + 1 ))
  sed -i '' -e "s|\(<key>CFBundleShortVersionString</key><string>\)[^<]*|\1$v|" -e "s|\(<key>CFBundleVersion</key><string>\)[^<]*|\1$build|" "$plist"
fi
git add "$plist" CHANGELOG.md
git diff --cached --quiet || git commit -m "chore(release): v$v"
git tag -a "v$v" -m "WoxBrowser $v"
# Ayrı ayrı: etiket, otomasyon dosyası depodayken varsın.
WOX_TESTED=1 git push origin main
WOX_TESTED=1 git push origin "v$v"
echo "Gönderildi. İlerleme: https://github.com/Webisso/wox-browser/actions"
scripts/runner.sh
