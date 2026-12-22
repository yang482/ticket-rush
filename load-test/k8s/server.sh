# run.sh가 배포 서버의 bash로 보내 실행한다. 재고 초기화 -> 상태 기록 -> 배포 -> 저장 확인
# 앞에 ACTION, SECONDS_TOTAL, STOCK이 붙어서 온다
cd ~/ticket-rush
dc() { docker compose -f compose.yaml -f infra/server/compose.yaml exec -T "$@" </dev/null; }
db() { dc postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "$1"' sh "$1"; }
k() { kubectl -n ticket-rush "$@"; }
say() { echo "$EPOCHREALTIME $*"; }
trap 'kill $(jobs -p) 2>/dev/null' EXIT

db "TRUNCATE TABLE reservation RESTART IDENTITY" > /dev/null
db "UPDATE event SET total_quantity = $STOCK, remaining_quantity = $STOCK WHERE id = 1" > /dev/null
dc redis redis-cli SET stock:event:1 "$STOCK" > /dev/null
dc redis redis-cli DEL reserved:event:1 > /dev/null

# 새로 뜨는 Pod까지 접근 로그를 따라간다. Pod가 지워지면 로그도 사라지므로 미리 받는다
follow() {
  local seen=" "
  while true; do
    for p in $(k get pods -l app=ticket-api -o jsonpath='{range .items[?(@.status.containerStatuses[0].state.running)]}{.metadata.name}{"\n"}{end}'); do
      [[ "$seen" == *" $p "* ]] && continue
      seen+="$p "
      k logs -f --since=1s "$p" 2>/dev/null | grep --line-buffered -E 'ACCESS|Tomcat started' | sed -u "s/^/LOG $p /" &
    done
    sleep 0.5
  done
}
follow &
# Service가 요청을 보낼 대상이 바뀐 시각
k get endpointslices -l kubernetes.io/service-name=ticket-api -w -o jsonpath='{range .endpoints[*]}{.targetRef.name}={.conditions.ready}{" "}{end}{"\n"}' \
  | while read -r line; do say "ENDPOINTS $line"; done &
sleep 2

say READY
sleep 12
if [[ "$ACTION" == restart ]]; then
  say DEPLOY_START
  k rollout restart deployment/ticket-api > /dev/null
  k rollout status deployment/ticket-api --timeout=120s > /dev/null && say DEPLOY_DONE || say DEPLOY_FAILED
fi
if [[ "$ACTION" == broken ]]; then
  # 설정 오타로 앱이 시작하다 종료되는 버전을 배포하고, 30초 뒤 이전 버전으로 되돌린다
  say DEPLOY_START; started=$SECONDS
  k set env deployment/ticket-api RESERVATION_STRATEGY=wrong-name > /dev/null
  k rollout status deployment/ticket-api --timeout=28s > /dev/null 2>&1 && say "DEPLOY_DONE (배포 성공으로 표시됨)" || say "DEPLOY_NOT_DONE (28초 안에 끝나지 않음)"
  while (( SECONDS < started + 30 )); do sleep 0.2; done
  say "PODS $(k get pods -l app=ticket-api --no-headers | awk '{printf "%s %s %s 재시작 %s, ", $1, $2, $3, $4}')"
  say ROLLBACK_START
  k rollout undo deployment/ticket-api > /dev/null
  k rollout status deployment/ticket-api --timeout=120s > /dev/null && say ROLLBACK_DONE || say ROLLBACK_FAILED
fi
while (( SECONDS < SECONDS_TOTAL )); do sleep 1; done

# 접수된 예매가 모두 저장될 때까지 기다린다 (최대 30초)
for _ in $(seq 30); do
  saved=$(db "SELECT count(*) FROM reservation"); reserved=$(dc redis redis-cli SCARD reserved:event:1 | tr -d '\r')
  [[ "$saved" == "$reserved" ]] && break
  sleep 1
done
say "STOCK db=$(db "SELECT remaining_quantity FROM event WHERE id = 1") redis=$(dc redis redis-cli GET stock:event:1 | tr -d '\r') reserved=$reserved"
db "SELECT request_id FROM reservation" | sed 's/^/SAVED /'
say END
