#!/usr/bin/env bash
# 측정 부하 중 컨슈머 프로세스를 멈췄다가 다시 띄운다 (decisions/010)
# run.sh의 ON_LOAD_START로 실행한다. 출력은 결과 폴더의 fault.txt에 남는다.
#   SIGNAL=KILL|TERM  종료 방식 (기본 KILL)
#   STOP_AFTER=5      부하 시작 몇 초 뒤에 멈출지
#   DOWN_FOR=10       멈춘 뒤 몇 초 뒤에 다시 띄울지
set -euo pipefail
cd "$(dirname "$0")/../.."

now() { python3 -I -c 'import time; print(f"{time.time():.3f}")'; }

echo "signal=${SIGNAL:-KILL}"
sleep "${STOP_AFTER:-5}"
echo "stop_at=$(now)"
bash load-test/consumer.sh stop "${SIGNAL:-KILL}"
echo "stopped_at=$(now)"
sleep "${DOWN_FOR:-10}"
echo "start_at=$(now)"
bash load-test/consumer.sh start
echo "started_at=$(now)"
