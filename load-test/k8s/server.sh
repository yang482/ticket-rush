# run.sh가 배포 서버의 bash로 보내 실행한다. 재고 초기화 -> 상태 기록 -> 배포 -> 저장 확인
# 앞에 ACTION, SECONDS_TOTAL, STOCK이 붙어서 온다
cd "${SERVER_REPO:-$HOME/ticket-rush}"
dc() { docker compose -f compose.yaml -f infra/server/compose.yaml exec -T "$@" </dev/null; }
db() { dc postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "$1"' sh "$1"; }
k() { kubectl -n ticket-rush "$@"; }
say() { echo "$EPOCHREALTIME $*"; }
trap 'kill $(jobs -p) 2>/dev/null; [[ -z "${blocked:-}" ]] || block -D 2> /dev/null; [[ -z "${copy:-}" ]] || rm -rf "$copy"' EXIT

db "TRUNCATE TABLE reservation RESTART IDENTITY" > /dev/null
db "UPDATE event SET total_quantity = $STOCK, remaining_quantity = $STOCK WHERE id = 1" > /dev/null
dc redis redis-cli SET stock:event:1 "$STOCK" > /dev/null
dc redis redis-cli DEL reserved:event:1 > /dev/null

# 새로 뜨는 Pod까지 접근 로그를 따라간다. Pod가 지워지면 로그도 사라지므로 미리 받는다
follow() {
  local seen=" "
  while true; do
    for p in $(k get pods -l app=ticket-api -o jsonpath='{range .items[?(@.status.containerStatuses[0].state.running)]}{.metadata.name}/{.status.containerStatuses[0].containerID}{"\n"}{end}'); do
      # 같은 Pod에서 컨테이너만 다시 뜬 경우도 새로 따라간다
      [[ "$seen" == *" $p "* ]] && continue
      seen+="$p "; p=${p%%/*}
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

# 컨슈머가 어디까지 처리했다고 Kafka에 남겼는지
offset() { dc kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group reservation-saver --describe 2> /dev/null | awk '$2 == "reservations" { print $4 }'; }
[[ "$ACTION" != consumer-* ]] || { offset_start=$(offset); since=$(date -u +%Y-%m-%dT%H:%M:%SZ); }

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
if [[ "$ACTION" == deploy-broken-* ]]; then
  # 시작하다 죽는 버전을 deploy.sh로 배포한다. 되돌리기까지 deploy.sh가 스스로 하는지 본다
  target=${ACTION#deploy-broken-} # api 또는 consumer
  copy=$(mktemp -d); cp -a . "$copy/repo"
  sed -i 's|^\( *\)image: ticket-rush:dev.*|&\n\1args: ["--reservation.strategy=wrong-name"]|' "$copy/repo/infra/k8s/$target.yaml"
  # 새 커밋으로 만들어 이미지 태그를 바꾼다. 그래야 API와 컨슈머가 모두 새 버전으로 배포된다
  git -C "$copy/repo" -c user.name=test -c user.email=test@example.invalid commit -qam "broken $target"
  say "BEFORE $(k get deploy -o jsonpath='{range .items[*]}{.metadata.name}={.spec.template.spec.containers[0].image} {end}')"
  say DEPLOY_START
  bash "$copy/repo/infra/server/deploy.sh" < /dev/null 2>&1 | while read -r line; do say "DEPLOY_LOG $line"; done
  code=${PIPESTATUS[0]}
  say "DEPLOY_EXIT $code"
  rm -rf "$copy"
  say "PODS $(k get pods --no-headers | awk '{printf "%s %s %s 재시작 %s, ", $1, $2, $3, $4}')"
  k get deploy -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.template.spec.containers[0].image}{" "}{.spec.template.spec.containers[0].args}{"\n"}{end}' | while read -r l; do say "IMAGE $l"; done
fi
if [[ "$ACTION" == bad-config ]]; then
  # 공용 설정을 잘못 고쳐 deploy.sh로 배포한다. 스스로 되돌린 뒤, 새로 뜨는 Pod가 정상인지 본다
  image=$(k get deploy ticket-api -o jsonpath='{.spec.template.spec.containers[0].image}')
  copy=$(mktemp -d); cp -a . "$copy/repo"
  sed -i -E 's/^( *RESERVATION_STRATEGY)(: |=)kafka$/\1\2wrong-name/' "$copy"/repo/infra/k8s/config.*
  git -C "$copy/repo" -c user.name=test -c user.email=test@example.invalid commit -qam "bad config"
  say DEPLOY_START
  bash "$copy/repo/infra/server/deploy.sh" < /dev/null 2>&1 | while read -r line; do say "DEPLOY_LOG $line"; done
  say "DEPLOY_EXIT ${PIPESTATUS[0]}"
  used=$(k get deploy ticket-api -o jsonpath='{.spec.template.spec.containers[0].envFrom[0].configMapRef.name}')
  say "CONFIG 되돌린 API가 읽는 설정 $used 의 예매 방식: $(k get configmap "$used" -o jsonpath='{.data.RESERVATION_STRATEGY}')"
  # 서버 점검으로 Pod를 옮기듯, 기존 API Pod를 하나씩 지워 새로 뜨게 한다
  for p in $(k get pods -l app=ticket-api --field-selector=status.phase=Running -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==true)]}{.metadata.name}{"\n"}{end}'); do
    say "POD_DELETE $p"; k delete pod "$p" --wait=false > /dev/null; sleep 40
    say "PODS $(k get pods -l app=ticket-api --no-headers | awk '{printf "%s %s %s 재시작 %s, ", $1, $2, $3, $4}')"
  done
  # 원래 설정으로 되돌리고, 뜨지 못한 Pod를 바로 다시 띄운다
  say RESTORE
  kubectl kustomize infra/k8s | sed "s|image: ticket-rush:dev|image: ${image}|" | k apply -f - > /dev/null
  k delete pod --wait=false $(k get pods -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==false)]}{.metadata.name}{"\n"}{end}') > /dev/null 2>&1 || true
  k rollout status deployment/ticket-api --timeout=120s > /dev/null && k rollout status deployment/ticket-consumer --timeout=120s > /dev/null && say RESTORED
fi
if [[ "$ACTION" == pod-delete || "$ACTION" == api-kill || "$ACTION" == api-hang ]]; then
  # API Pod 하나에만 장애를 낸다. 컨테이너 안에서는 1번 프로세스를 강제 종료할 수 없어 노드에서 신호를 보낸다
  # 다시 뜬 적이 있는 Pod는 쿠버네티스가 재시작을 점점 늦추므로 고르지 않는다
  read -r pod node id < <(k get pods -l app=ticket-api -o jsonpath='{range .items[?(@.status.containerStatuses[0].restartCount==0)]}{.metadata.name} {.spec.nodeName} {.status.containerStatuses[0].containerID}{"\n"}{end}')
  [[ -n "$pod" ]] || { say "FAULT_ABORT 재시작한 적 없는 Pod가 없음"; exit 1; }
  pid=$(docker exec "$node" crictl inspect --output go-template --template '{{.info.pid}}' "${id#containerd://}" < /dev/null)
  [[ "$(docker exec "$node" cat "/proc/$pid/comm" < /dev/null)" == java ]] || { say "FAULT_ABORT java 프로세스가 아님"; exit 1; }
  k get pods -l app=ticket-api -w -o jsonpath='{.metadata.name} 준비={.status.containerStatuses[0].ready} 재시작={.status.containerStatuses[0].restartCount}{"\n"}' \
    | while read -r line; do say "POD $line"; done &
  sleep 1
  say "FAULT_START $ACTION $pod"; started=$SECONDS
  case "$ACTION" in
    pod-delete) k delete pod "$pod" --wait=false > /dev/null ;;
    api-kill) docker exec "$node" kill -KILL "$pid" < /dev/null ;;
    api-hang)
      docker exec "$node" kill -STOP "$pid" < /dev/null
      while (( SECONDS < started + 60 )); do sleep 0.2; done
      # 60초 뒤에도 같은 프로세스가 남아 있으면 다시 움직이게 한다. 밀린 요청을 뒤늦게 처리하는지 본다
      if docker exec "$node" kill -CONT "$pid" < /dev/null 2> /dev/null; then say "RESUME 멈췄던 프로세스가 다시 움직임"; else say "RESUME_SKIP 멈췄던 프로세스는 이미 없음"; fi ;;
  esac
fi
if [[ "$ACTION" == consumer-* ]]; then
  # 컨슈머에 장애를 낸다. 다시 뜬 적이 있는 Pod는 쿠버네티스가 재시작을 늦추므로 고르지 않는다
  read -r cpod node id < <(k get pods -l app=ticket-consumer -o jsonpath='{range .items[?(@.status.containerStatuses[0].restartCount==0)]}{.metadata.name} {.spec.nodeName} {.status.containerStatuses[0].containerID}{"\n"}{end}')
  [[ -n "$cpod" ]] || { say "FAULT_ABORT 재시작한 적 없는 Pod가 없음"; exit 1; }
  pid=$(docker exec "$node" crictl inspect --output go-template --template '{{.info.pid}}' "${id#containerd://}" < /dev/null)
  [[ "$(docker exec "$node" cat "/proc/$pid/comm" < /dev/null)" == java ]] || { say "FAULT_ABORT java 프로세스가 아님"; exit 1; }
  k get pods -l app=ticket-consumer -w -o jsonpath='{.metadata.name} 준비={.status.containerStatuses[0].ready} 재시작={.status.containerStatuses[0].restartCount}{"\n"}' \
    | while read -r line; do say "POD $line"; done &
  if [[ "$ACTION" == consumer-kill-uncommitted ]]; then
    # DB에는 저장하고 Kafka에 처리 완료(오프셋)를 남기기 전에 죽는 경우를 확실히 만든다
    # 공연 행을 두 번 이어서 잠가, 쌓인 메시지를 받은 컨슈머가 저장하다 기다리게 한다
    say "PREPARE DB 행 잠금"
    db "BEGIN; SELECT 1 FROM event WHERE id = 1 FOR UPDATE; SELECT pg_sleep(3); COMMIT" > /dev/null &
    sleep 1
    db "BEGIN; SELECT 1 FROM event WHERE id = 1 FOR UPDATE; SELECT pg_sleep(4); COMMIT" > /dev/null & lock=$!
    sleep 4.5
    # 이 컨슈머에서 Kafka로 가는 연결만 끊은 뒤 잠금이 풀리면, DB 저장은 끝나고 오프셋은 남기지 못한다
    # Kafka를 멈추는 방법은 쓸 수 없다. 이미 보낸 오프셋이 버퍼에 남았다가 Kafka가 다시 움직이면 처리된다
    cip=$(k get pod "$cpod" -o jsonpath='{.status.podIP}')
    block() { docker exec "$node" iptables "$1" FORWARD -s "$cip" -p tcp --dport 9092 -j REJECT --reject-with tcp-reset < /dev/null; }
    block -I; blocked=1; say "BLOCK 컨슈머와 Kafka의 연결 끊음"
    wait "$lock"; sleep 0.5
  else
    sleep 1
  fi
  say "FAULT_START $ACTION $cpod"
  case "$ACTION" in
    consumer-delete) k delete pod "$cpod" --wait=false > /dev/null ;;
    consumer-hang)
      docker exec "$node" kill -STOP "$pid" < /dev/null; sleep 60
      # API 멈춤과 같다. 60초 뒤에도 같은 프로세스가 남아 있으면 다시 움직이게 한다
      if docker exec "$node" kill -CONT "$pid" < /dev/null 2> /dev/null; then say "RESUME 멈췄던 프로세스가 다시 움직임"; else say "RESUME_SKIP 멈췄던 프로세스는 이미 없음"; fi ;;
    *) docker exec "$node" kill -KILL "$pid" < /dev/null ;;
  esac
  if [[ -n "${blocked:-}" ]]; then sleep 1; block -D; blocked=; say "UNBLOCK 연결 복구"; fi
  if [[ "$ACTION" == consumer-kill* ]]; then
    saved_at_kill=$(db "SELECT count(*) FROM reservation"); done_at_kill=$(( $(offset) - offset_start ))
    say "AT_KILL DB에 저장 $saved_at_kill, Kafka에 처리 완료로 남김 $done_at_kill, 저장했지만 남기지 못함 $(( saved_at_kill - done_at_kill ))"
  fi
fi
if [[ "$ACTION" == argocd-* ]]; then
  # Argo CD가 본 상태와 Pod, 설정이 바뀔 때마다 남긴다
  while true; do
    now="$(k -n argocd get app ticket-rush -o jsonpath='APP {.status.sync.revision} {.status.sync.status} {.status.health.status} 동기화={.status.operationState.phase}' | sed -E 's/^(APP [0-9a-f]{7})[0-9a-f]*/\1/')"
    now+=" | $(k get pods --no-headers -o custom-columns=N:.metadata.name,I:.spec.containers[0].image,R:.status.containerStatuses[0].ready | awk '{ split($1, a, "-"); n = split($2, b, ":"); printf "%s-%s %s 준비=%s, ", a[2], a[3], b[n], $3 }')"
    now+="| $(k get cm -o name | sed -n 's/.*ticket-rush-config-//p' | paste -sd' ')"
    [[ "$now" == "${before:-}" ]] || say "$now"
    before=$now; sleep 1
  done &
fi
if [[ "$ACTION" == argocd-bad-config ]]; then
  # 실패로 표시된 뒤, 서버 점검으로 옮기듯 정상 API Pod 하나를 지운다. 이전 설정이 남아 있어야 새로 뜬다
  for _ in $(seq 240); do [[ "$(k -n argocd get app ticket-rush -o jsonpath='{.status.health.status}')" == Degraded ]] && break; sleep 1; done
  p=$(k get pods -l app=ticket-api -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==true)]}{.metadata.name}{"\n"}{end}' | head -1)
  say "POD_DELETE $p"; k delete pod "$p" --wait=false > /dev/null
fi
if [[ "$ACTION" == argocd-drift ]]; then
  spec() { k get deploy ticket-api -o jsonpath="$1"; }
  # 바꾼 값이 돌아올 때까지 약 1분 기다린다
  healed() {
    local s=$EPOCHREALTIME
    for _ in $(seq 90); do [[ "$(spec "$1")" == "$2" ]] && { say "HEALED $3 $(awk "BEGIN { printf \"%.1f\", $EPOCHREALTIME - $s }")초"; return; }; sleep 0.5; done
    say "NOT_HEALED $3 $(awk "BEGIN { printf \"%.0f\", $EPOCHREALTIME - $s }")초 동안 돌아오지 않음"
  }
  image=$(spec '{.spec.template.spec.containers[0].image}'); envs=$(spec '{.spec.template.spec.containers[0].env[*].name}')
  say "DEPLOY_START Pod 수를 1로"; k scale deployment/ticket-api --replicas=1 > /dev/null; healed '{.spec.replicas}' 2 "Pod 수"; sleep 30
  say "CHANGE 이미지를 다른 태그로"; k set image deployment/ticket-api app=ticket-rush:other > /dev/null; healed '{.spec.template.spec.containers[0].image}' "$image" "이미지"; sleep 15
  say "CHANGE Git에 없는 환경 변수를 추가 (앱이 뜨지 못하는 값)"; k set env deployment/ticket-api RESERVATION_STRATEGY=wrong-name > /dev/null; healed '{.spec.template.spec.containers[0].env[*].name}' "$envs" "환경 변수"
  say "CLEANUP 추가한 환경 변수 삭제"; k set env deployment/ticket-api RESERVATION_STRATEGY- > /dev/null
fi
while (( SECONDS < SECONDS_TOTAL )); do sleep 1; done
if [[ -n "${pod:=${cpod:-}}" ]]; then
  k get events --field-selector "involvedObject.name=$pod" --sort-by=.lastTimestamp -o jsonpath='{range .items[*]}{.lastTimestamp} {.reason} x{.count} {.message}{"\n"}{end}' | grep -E 'Unhealthy|Killing|BackOff' | while read -r line; do say "EVENT $line"; done
fi

# 접수된 예매가 모두 저장될 때까지 기다린다 (최대 30초)
for _ in $(seq 30); do
  saved=$(db "SELECT count(*) FROM reservation"); reserved=$(dc redis redis-cli SCARD reserved:event:1 | tr -d '\r')
  [[ "$saved" == "$reserved" ]] && break
  sleep 1
done
say "STOCK db=$(db "SELECT remaining_quantity FROM event WHERE id = 1") redis=$(dc redis redis-cli GET stock:event:1 | tr -d '\r') reserved=$reserved"
if [[ "$ACTION" == consumer-* ]]; then
  # 파티션을 다시 받은 시각과, 이미 저장된 메시지를 다시 받아 건너뛴 수
  for p in $(k get pods -l app=ticket-consumer -o name); do
    k logs "$p" --since-time="$since" | grep -E '중복 메시지|partitions assigned: \[res|Started .* in |ERROR' | while read -r at rest; do echo "$(date -d "$at" +%s.%N) CONSUMER ${rest##* : }"; done
  done
  say "OFFSET 처리 완료 $(( $(offset) - offset_start ))"
fi
db "SELECT request_id, extract(epoch FROM created_at) FROM reservation" | tr '|' ' ' | sed 's/^/SAVED /'
say END
