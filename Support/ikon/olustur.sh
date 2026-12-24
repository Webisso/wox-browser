#!/bin/bash
# ikon.svg değişince çalıştır: Support/AppIcon.icns ve Support/Assets.car dosyalarını yeniden üretir.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/AppIcon.icon/Assets" "$t/out"
swift ciz.swift ikon.svg "$t/AppIcon.icon/Assets/ikon.png"
cp icon.json "$t/AppIcon.icon/"
xcrun actool "$t/AppIcon.icon" --compile "$t/out" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist "$t/p.plist" >/dev/null
cp "$t/out/AppIcon.icns" "$t/out/Assets.car" ..
echo "İkon hazır"
