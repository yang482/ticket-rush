#!/usr/bin/env bash
# 컨슈머 전용 프로세스를 띄우거나 멈춘다 (decisions/010)
# API 프로세스(8080)는 SPRING_KAFKA_LISTENER_AUTOSTARTUP=false 로 컨슈머를 끄고 띄운다.
# 사용법:
#   bash load-test/consumer.sh start          # 컨슈머 프로세스 시작 (포트 CONSUMER_PORT, 기본 8081)
#   bash load-test/consumer.sh stop [KILL|TERM]  # KILL: 강제 종료(kill -9), TERM: 정상 종료 (기본)
#   INSTANCE_ID=consumer-1 bash load-test/consumer.sh start  # 고정 멤버십(group.instance.id)으로 시작 (20)
set -euo pipefail
cd "$(dirname "$0")/.."

pidfile=build/consumer.pid
port="${CONSUMER_PORT:-8081}"

case "${1:?start 또는 stop}" in
  start)
    # 고정 멤버십: 키에 점이 있어 환경 변수로는 못 넘기므로 실행 인자로 준다
    args=()
    if [[ -n "${INSTANCE_ID:-}" ]]; then
      args+=("--spring.kafka.consumer.properties[group.instance.id]=${INSTANCE_ID}")
    fi
    SERVER_PORT="$port" RESERVATION_STRATEGY=kafka \
      RESERVATION_KAFKA_BATCHSIZE="${RESERVATION_KAFKA_BATCHSIZE:-500}" \
      java -jar build/libs/ticket-rush-0.0.1-SNAPSHOT.jar ${args[@]+"${args[@]}"} >> build/consumer.log 2>&1 &
    echo $! > "$pidfile"
    for _ in $(seq 1 120); do
      curl -fs "localhost:${port}/actuator/health" > /dev/null 2>&1 && exit 0
      sleep 0.5
    done
    echo "컨슈머 프로세스가 60초 안에 뜨지 않았습니다. build/consumer.log 를 확인하세요." >&2
    exit 1
    ;;
  stop)
    pid=$(cat "$pidfile")
    kill -s "${2:-TERM}" "$pid"
    # 정상 종료는 처리 중인 배치를 마치고 오프셋을 커밋한 뒤 끝난다. 끝날 때까지 기다린다
    while kill -0 "$pid" 2> /dev/null; do sleep 0.1; done
    ;;
  *)
    echo "start 또는 stop 을 넣어주세요" >&2
    exit 1
    ;;
esac
