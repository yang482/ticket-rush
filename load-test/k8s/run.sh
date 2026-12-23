#!/usr/bin/env bash
# 일정한 부하 중에 배포하고, 실패한 요청과 유실, 중복을 센다 (decisions/012)
# 부하는 이 장비에서, 배포와 DB 조회는 배포 서버에서 실행한다.
# 사용법: BASE_URL=http://<서버>:30080 REMOTE=<표준 입력의 스크립트를 서버의 bash로 실행하는 명령> \
#           bash load-test/k8s/run.sh 22-no-probe
#   응답한 Pod를 기록하려면 먼저 서버에서 access-log.sh on 을 실행한다
#   ACTION=none 이면 배포 없이 부하만 준다 (대조군). broken 이면 뜨지 못하는 버전을 배포한 뒤 되돌린다
#   deploy-broken-api, deploy-broken-consumer 는 deploy.sh로 깨진 버전을 배포해 스스로 되돌리는지 본다
#   bad-config 는 공용 설정을 잘못 고쳐 배포하고, 되돌린 뒤 새로 뜨는 Pod가 정상인지 본다
#   pod-delete, api-kill, api-hang 은 API Pod 하나를 삭제하거나, 프로세스를 강제 종료하거나, 60초 동안 멈춘다
#   consumer-delete, consumer-kill, consumer-hang 은 컨슈머를 삭제하거나, 강제 종료하거나, 60초 동안 멈춘다. consumer-kill-uncommitted 는 DB 저장 뒤 오프셋을 남기기 전에 죽인다
#   argocd-broken-api, argocd-broken-consumer, argocd-bad-config 는 깨진 버전을 Git에 푸시하고, 실패로 표시되면 Git에서 되돌린다 (argocd.sh)
#     REFRESH=0 이면 Argo CD가 스스로 변경을 찾을 때까지 기다린다
#   argocd-drift 는 클러스터를 직접 바꿔 Argo CD가 Git의 상태로 되돌리는지 본다
set -euo pipefail
cd "$(dirname "$0")/../.."
label=$1; : "${BASE_URL:?}" "${REMOTE:?}"
ACTION=${ACTION:-restart}
# 되돌린 뒤 회복까지 보려면 더 오래 보내야 한다
case "$ACTION" in broken) seconds=90 ;; deploy-broken-*) seconds=190 ;; bad-config) seconds=260 ;; argocd-drift) seconds=200 ;; argocd-*) if [[ "${REFRESH:-1}" == 0 ]]; then seconds=540; else seconds=240; fi ;; api-hang|consumer-kill*|consumer-hang) seconds=90 ;; *) seconds=60 ;; esac
out="load-test/results/k8s/${label}/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$out"

{ echo "SERVER_REPO=${SERVER_REPO:-} ACTION=$ACTION SECONDS_TOTAL=$((seconds + 12)) STOCK=100000"; cat load-test/k8s/server.sh; } | "$REMOTE" > "$out/server.log" &
remote=$!
trap 'kill "$remote" 2>/dev/null || true' EXIT
for _ in $(seq 60); do grep -q ' READY$' "$out/server.log" && break; sleep 0.5; done
grep -q ' READY$' "$out/server.log" || { echo "서버 준비가 되지 않았습니다: $out/server.log" >&2; exit 1; }

if [[ "$ACTION" == argocd-b* ]]; then bash load-test/k8s/argocd.sh "$ACTION" "$out" & git_side=$!; fi
BASE_URL="$BASE_URL" DURATION="${seconds}s" k6 run -q --summary-mode=disabled --out "json=$out/k6.json" load-test/k8s/steady.js 2> "$out/k6.err"
# 결과를 리포에 남기므로 두 장비의 IP 주소를 가린다
sed -E -i.bak 's/[0-9]+(\.[0-9]+){3}/<ip>/g' "$out/k6.err" && rm "$out/k6.err.bak"
wait "$remote"
if [[ -n "${git_side:-}" ]]; then
  wait "$git_side"
  cat "$out/git.log" "$out/server.log" > "$out/merged" && mv "$out/merged" "$out/server.log" && rm "$out/git.log"
fi
python3 load-test/k8s/summarize.py "$out" | tee "$out/summary.txt"
rm "$out/k6.json"   # 요청별 기록은 requests.csv에 남는다

# API 장애 실험은 실패한 요청을 같은 requestId로 다시 보내, 모두 저장되고 재고가 맞는지 본다 (decisions/011)
case "$ACTION" in pod-delete|api-*|consumer-*|argocd-*)
  codes=$(awk -F, 'NR > 1 && $5 != 202 { print $1 }' "$out/requests.csv" | while read -r id; do
    curl -s -o /dev/null -m 10 -w '%{http_code}\n' -H 'Content-Type: application/json' -d "{\"requestId\":\"$id\",\"eventId\":1,\"userId\":1}" "$BASE_URL/api/reservations" || true
  done | sort | uniq -c | awk '{ printf "%s %s건 ", $2, $1 }')
  sleep 2
  { echo "SERVER_REPO=${SERVER_REPO:-}"; cat <<'EOS'
cd "${SERVER_REPO:-$HOME/ticket-rush}"; dc() { docker compose -f compose.yaml -f infra/server/compose.yaml exec -T "$@" </dev/null; }
echo "저장 $(dc postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "SELECT count(*), count(DISTINCT request_id), (SELECT remaining_quantity FROM event WHERE id = 1) FROM reservation"' | awk -F'|' '{ print $1 "건(중복 " $1 - $2 "), db=" $3 }') redis=$(dc redis redis-cli GET stock:event:1 | tr -d '\r')"
EOS
  } | "$REMOTE" | sed "s/^/같은 ID로 재시도: ${codes:-실패한 요청 없음 }-> /" | tee -a "$out/summary.txt" ;;
esac
