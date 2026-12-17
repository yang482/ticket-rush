#!/usr/bin/env bash
# 재고 초기화 -> 부하 -> 정합성 확인
# 사용법: PEAK_RPS=500 bash load-test/run.sh 01-no-lock
set -euo pipefail
cd "$(dirname "$0")/.."

label="${1:?실험 이름을 넣어주세요. 예: bash load-test/run.sh 01-no-lock}"
mkdir -p load-test/results
out="load-test/results/${label}-$(date +%Y%m%d-%H%M%S)"

db() {
  docker compose exec -T postgres sh -c \
    'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
}

db < load-test/reset.sql
# k6가 실패해도 정합성 결과는 남긴다
k6_status=0
k6 run --summary-export "${out}.json" load-test/reserve.js || k6_status=$?
db < load-test/verify.sql | tee "${out}-verify.txt"
echo "결과: ${out}.json"
exit "$k6_status"
