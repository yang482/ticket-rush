#!/usr/bin/env bash
# 방식 확인 -> 워밍업 -> 재고 초기화 -> 부하 -> 정합성 확인
# 측정 절차는 docs/experiments/redis-kafka/README.md
# 사용법: PEAK_RPS=500 bash load-test/run.sh 01-no-lock
#   재고를 바꾸려면 STOCK=100000 (기본 1000)
#   kafka 방식에서 BACKLOG=1이면 판매 중 컨슈머를 멈춰 두고, 끝난 뒤 쌓인 메시지를 처리하는 속도를 잰다 (decisions/009)
#   ON_LOAD_START에 명령을 주면 측정 부하와 동시에 실행한다. 장애 실험용 (decisions/010)
#     예: ON_LOAD_START="bash load-test/faults/stop-consumer.sh"
#   실험 이름은 "번호-서버 방식"으로 시작해야 한다. 뒤에 설명을 붙일 수 있다 (예: 05-no-lock-pool20)
set -euo pipefail
cd "$(dirname "$0")/.."

label="${1:?실험 이름을 넣어주세요. 예: bash load-test/run.sh 01-no-lock}"
export BASE_URL="${BASE_URL:-http://localhost:8080}"
# 재고는 매 회차 이 값으로 초기화한다. 이전 실험에서 바꾼 값이 남지 않게 기본값도 항상 적용한다
STOCK="${STOCK:-1000}"
if [[ ! "$STOCK" =~ ^[1-9][0-9]*$ ]]; then
  echo "STOCK은 양의 정수여야 합니다: ${STOCK}" >&2
  exit 1
fi

# 실험 이름과 서버에서 켜진 방식이 다르면 다른 방식의 수치가 기록된다 (decisions/001)
strategy=$(curl -fsS "${BASE_URL}/actuator/info" 2>/dev/null | sed -n 's/.*"strategy":"\([^"]*\)".*/\1/p' || true)
if [[ -z "$strategy" ]]; then
  echo "서버 방식을 확인하지 못했습니다. 서버가 ${BASE_URL} 에서 실행 중인지 확인하세요." >&2
  exit 1
fi
if [[ ! "$label" =~ ^[0-9]+-${strategy}(-|$) ]]; then
  echo "실험 이름(${label})과 서버 방식(${strategy})이 다릅니다. 이름을 NN-${strategy} 형태로 바꾸거나 서버 방식을 확인하세요." >&2
  exit 1
fi

BACKLOG="${BACKLOG:-0}"
if [[ "$BACKLOG" == "1" && "$strategy" != "kafka" ]]; then
  echo "BACKLOG=1은 kafka 방식에서만 쓸 수 있습니다 (서버 방식: ${strategy})" >&2
  exit 1
fi
# BACKLOG=1일 때 컨슈머를 멈추거나 켠다. 아니면 아무것도 하지 않는다
consumers() {
  [[ "$BACKLOG" == "1" ]] || return 0
  curl -fsS -X POST "${BASE_URL}/internal/consumers/$1" > /dev/null
}

# 결과는 실험 이름/실행 시각 폴더에 모은다
out="load-test/results/redis-kafka/${label}/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$out"

db() {
  docker compose exec -T postgres sh -c \
    'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"' sh "$@"
}

reset() {
  db -v stock="$STOCK" < load-test/reset.sql
  # Redis 방식이 쓰는 재고도 같은 값으로 맞춘다. 다른 방식에서는 쓰이지 않는다
  docker compose exec -T redis redis-cli SET stock:event:1 "$STOCK" > /dev/null
  docker compose exec -T redis redis-cli DEL reserved:event:1 > /dev/null
}

# kafka 방식은 응답 뒤에 컨슈머가 저장한다 (decisions/008).
# 접수된 수(Redis의 requestId 집합 크기)만큼 DB에 저장될 때까지 기다린다. 걸린 시간을 반환한다
wait_saved() {
  [[ "$strategy" == "kafka" ]] || { echo 0; return; }
  local start accepted saved
  start=$(date +%s)
  accepted=$(docker compose exec -T redis redis-cli SCARD reserved:event:1 | tr -d '\r')
  while :; do
    saved=$(db -qtA -c 'SELECT COUNT(*) FROM reservation' | tr -d '\r')
    (( saved >= accepted )) && break
    if (( $(date +%s) - start >= ${DRAIN_TIMEOUT:-300} )); then
      echo "저장 대기 시간 초과: 접수 ${accepted}, 저장 ${saved}" >&2
      break
    fi
    sleep 0.5
  done
  echo $(( $(date +%s) - start ))
}

# 실험 문서의 "환경" 칸에 옮겨 적을 값
{
  echo "strategy=${strategy}"
  # kafka 방식의 튜닝 값(파티션, 컨슈머, 배치 크기)까지 서버 설정을 그대로 남긴다
  echo "server_info=$(curl -fsS "${BASE_URL}/actuator/info")"
  echo "commit=$(git describe --always --dirty)"
  echo "peak_rps=${PEAK_RPS:-500}"
  echo "stock=${STOCK}"
  echo "backlog=${BACKLOG}"
  echo "on_load_start=${ON_LOAD_START:-}"
  echo "max_vus=${MAX_VUS:-2000}"
  echo "warmup=${WARMUP_RPS:-2000}rps x ${WARMUP_DURATION:-30s}, rest ${WARMUP_REST:-10}s"
  echo "started_at=$(date -Iseconds)"
} | tee "${out}/meta.txt"

# 워밍업도 재고를 쓰므로 앞뒤로 초기화한다
reset
consumers stop
echo "워밍업 중..."
WARMUP=1 k6 run --quiet --summary-mode=disabled load-test/reserve.js
# 워밍업 메시지가 초기화 뒤에 저장되지 않게 다 저장될 때까지 기다린다
consumers start
wait_saved > /dev/null
consumers stop
reset
# 워밍업의 여파(대기 요청, GC, DB 쓰기)가 측정에 섞이지 않게 쉰다.
# Tomcat이 늘린 작업 스레드는 60초 놀면 정리되므로 그보다 짧게 둔다
sleep "${WARMUP_REST:-10}"

# k6가 실패해도 정합성 결과는 남긴다
k6_status=0
# 장애 실험: 측정 부하와 동시에 장애 명령을 실행하고, 출력(시각 기록)은 fault.txt에 남긴다
fault=""
if [[ -n "${ON_LOAD_START:-}" ]]; then
  bash -c "$ON_LOAD_START" > "${out}/fault.txt" 2>&1 &
  fault=$!
fi
# k6가 쓴 CPU 시간도 남긴다. (user + sys) / real 이 코어 수에 가까우면 k6가 한계일 수 있다
/usr/bin/time -p -o "${out}/k6time.txt" \
  k6 run --summary-export "${out}/summary.json" load-test/reserve.js || k6_status=$?
# 장애 명령이 컨슈머를 다시 띄우는 중일 수 있어 끝날 때까지 기다린 뒤 저장 완료를 확인한다
if [[ -n "$fault" ]]; then
  wait "$fault" || echo "장애 명령이 실패했습니다. ${out}/fault.txt 를 확인하세요." >&2
fi
# kafka 방식: k6가 끝난 뒤 컨슈머가 남은 저장을 마치기까지 걸린 시간(초). 다른 방식은 0
# BACKLOG=1이면 여기서 컨슈머를 켜므로, 쌓인 메시지를 모두 처리하는 시간이 된다
consumers start
drain=$(wait_saved)
{
  echo "drain_seconds=${drain}"
  if [[ "$strategy" == "kafka" ]]; then
    # 초당 저장 수 = 저장한 수 ÷ (마지막 저장 시각 - 첫 저장 시각)
    # BACKLOG=1이면 모두 판매 뒤에 저장되므로 컨슈머의 저장 능력이다 (009).
    # 아니면 판매와 동시에 저장한 속도다. 컨슈머가 판매를 따라잡으면 판매 속도와 같아진다 (17)
    db -qtA -c "SELECT 'saves_per_second=' || ROUND(COUNT(*) / NULLIF(EXTRACT(EPOCH FROM MAX(created_at) - MIN(created_at)), 0)) FROM reservation" | tr -d '\r'
    # 저장 사이의 가장 긴 공백(초). 장애 실험에서 컨슈머가 멈춰 있던 시간을 보여 준다 (010)
    db -qtA -c "SELECT 'max_save_gap_seconds=' || ROUND(EXTRACT(EPOCH FROM MAX(gap))::numeric, 2) FROM (SELECT created_at - LAG(created_at) OVER (ORDER BY created_at) AS gap FROM reservation) t" | tr -d '\r'
  fi
} | tee "${out}/drain.txt"
db < load-test/verify.sql | tee "${out}/verify.txt"
echo "결과: ${out}/"
exit "$k6_status"
