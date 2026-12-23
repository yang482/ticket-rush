#!/usr/bin/env bash
# 일정한 부하 중에 배포하고, 실패한 요청과 유실, 중복을 센다 (decisions/012)
# 부하는 이 장비에서, 배포와 DB 조회는 배포 서버에서 실행한다.
# 사용법: BASE_URL=http://<서버>:30080 REMOTE=<표준 입력의 스크립트를 서버의 bash로 실행하는 명령> \
#           bash load-test/k8s/run.sh 22-no-probe
#   응답한 Pod를 기록하려면 먼저 서버에서 access-log.sh on 을 실행한다
#   ACTION=none 이면 배포 없이 부하만 준다 (대조군). broken 이면 뜨지 못하는 버전을 배포한 뒤 되돌린다
#   deploy-broken-api, deploy-broken-consumer 는 deploy.sh로 깨진 버전을 배포해 스스로 되돌리는지 본다
#   bad-config 는 공용 설정을 잘못 고쳐 배포하고, 되돌린 뒤 새로 뜨는 Pod가 정상인지 본다
set -euo pipefail
cd "$(dirname "$0")/../.."
label=$1; : "${BASE_URL:?}" "${REMOTE:?}"
ACTION=${ACTION:-restart}
# 되돌린 뒤 회복까지 보려면 더 오래 보내야 한다
case "$ACTION" in broken) seconds=90 ;; deploy-broken-*) seconds=190 ;; bad-config) seconds=260 ;; *) seconds=60 ;; esac
out="load-test/results/k8s/${label}/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$out"

{ echo "SERVER_REPO=${SERVER_REPO:-} ACTION=$ACTION SECONDS_TOTAL=$((seconds + 12)) STOCK=100000"; cat load-test/k8s/server.sh; } | "$REMOTE" > "$out/server.log" &
remote=$!
trap 'kill "$remote" 2>/dev/null || true' EXIT
for _ in $(seq 60); do grep -q ' READY$' "$out/server.log" && break; sleep 0.5; done
grep -q ' READY$' "$out/server.log" || { echo "서버 준비가 되지 않았습니다: $out/server.log" >&2; exit 1; }

BASE_URL="$BASE_URL" DURATION="${seconds}s" k6 run -q --summary-mode=disabled --out "json=$out/k6.json" load-test/k8s/steady.js 2> "$out/k6.err"
# 결과를 리포에 남기므로 두 장비의 IP 주소를 가린다
sed -E -i.bak 's/[0-9]+(\.[0-9]+){3}/<ip>/g' "$out/k6.err" && rm "$out/k6.err.bak"
wait "$remote"
python3 load-test/k8s/summarize.py "$out" | tee "$out/summary.txt"
rm "$out/k6.json"   # 요청별 기록은 requests.csv에 남는다
