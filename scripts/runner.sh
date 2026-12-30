#!/bin/bash
# Bekleyen GitHub Actions işlerini bu Mac'te çalıştırır, iş kalmayınca kapanır: ./scripts/runner.sh
# Depo herkese açık ve imza sertifikası bu Mac'te: runner sürekli açık durmaz, sırada bizim
# gönderimimizden başka bir iş (ör. çekme isteği) varsa hiç açılmaz.
set -euo pipefail
runner="${WOX_RUNNER:-$HOME/actions-runner}"
api=https://api.github.com/repos/Webisso/wox-browser/actions/runs
[[ -f "$runner/.runner" ]] || { echo "Bu Mac'te kayıtlı runner yok: $runner"; exit 1; }
if pgrep -qf "Runner.Listener"; then echo "Runner zaten açık"; exit 1; fi

# Bekleyen iş sayısını yazar; yabancı iş varsa durur.
waiting() {
  curl -fsS "$api?per_page=50" | python3 -I -c '
import json, sys
# Yeni iş, öncekinin iptali bitene kadar "queued" değil "pending" görünür.
runs = [r for r in json.load(sys.stdin)["workflow_runs"] if r["status"] != "completed"]
other = [r for r in runs if r["event"] not in ("push", "workflow_dispatch") or (r["head_repository"] or {}).get("full_name") != "Webisso/wox-browser"]
for r in other: print("Sırada bizim olmayan iş var:", r["html_url"], file=sys.stderr)
sys.exit(1) if other else print(len(runs))'
}

# Tek iş çalıştırır. GitHub'ın listesi geriden gelebilir: iki dakikada iş gelmezse beklemeyi bırakır.
one() {
  local log pid
  log=$(mktemp)
  # İş sürerken Mac uyursa GitHub bağlantıyı kopmuş sayar.
  caffeinate -is "$runner/run.sh" --once > >(tee "$log") 2>&1 &
  pid=$!
  for _ in $(seq 60); do
    sleep 2
    kill -0 $pid 2>/dev/null || break
    if grep -q "Running job" "$log"; then break; fi
  done
  if ! grep -q "Running job" "$log"; then
    echo "İş gelmedi, runner kapatılıyor."
    pkill -INT -f "$runner/bin/Runner.Listener" || true
    wait $pid || true
    exit 0
  fi
  wait $pid
}

# Yeni gönderilen etiketin işi birkaç saniye sonra görünür.
for _ in 1 2 3 4 5 6; do n=$(waiting); [[ "$n" == 0 ]] || break; sleep 5; done
while [[ "$n" != 0 ]]; do
  echo "Bekleyen iş: $n"
  one
  sleep 5
  n=$(waiting)
done
echo "Bekleyen iş kalmadı."
