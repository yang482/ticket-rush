# API의 접근 로그를 켜거나 끈다. 켜면 요청마다 어느 Pod가 응답했는지 Pod 로그에 남는다
# Pod가 다시 뜨므로 실험 앞뒤에 한 번씩만 실행한다. deploy.sh로 다시 배포해도 꺼지지 않는다
# 사용법: (배포 서버에서) bash load-test/k8s/access-log.sh on|off
set -euo pipefail
p=SERVER_TOMCAT_ACCESSLOG
case "${1:-}" in
  # /dev/stdout에 쓰게 해 파일 대신 Pod 로그로 보낸다
  on) env=("${p}_ENABLED=true" "${p}_DIRECTORY=/dev" "${p}_PREFIX=stdout" "${p}_SUFFIX=" "${p}_FILEDATEFORMAT="
           "${p}_ROTATE=false" "${p}_BUFFERED=false" "${p}_PATTERN=ACCESS %{X-Request-Id}i %s %D") ;;
  off) env=("${p}_ENABLED-" "${p}_DIRECTORY-" "${p}_PREFIX-" "${p}_SUFFIX-" "${p}_FILEDATEFORMAT-"
            "${p}_ROTATE-" "${p}_BUFFERED-" "${p}_PATTERN-") ;;
  *) echo "사용법: access-log.sh on|off" >&2; exit 1 ;;
esac
kubectl -n ticket-rush set env deployment/ticket-api "${env[@]}"
kubectl -n ticket-rush rollout status deployment/ticket-api --timeout=120s
