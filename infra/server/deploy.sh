#!/usr/bin/env bash
# 배포 서버에서 현재 커밋을 빌드해 kind에 배포한다. 실패하면 이전 버전으로 되돌린다 (decisions/012)
# 먼저 클러스터(infra/kind/cluster.yaml)와 Compose(infra/server/compose.yaml)를 띄운다.
# 사용법: bash infra/server/deploy.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

tag=$(git rev-parse --short HEAD)
# 커밋하지 않은 변경이나 새 파일이 있으면 표시한다. 태그만 보고 커밋된 버전으로 오해하지 않게 한다
if [[ -n "$(git status --porcelain)" ]]; then tag="${tag}-dirty"; fi
image="ticket-rush:${tag}"
k() { kubectl --context kind-ticket-rush -n ticket-rush "$@"; }

echo "== 빌드: ${image}"
# 증명 정보(provenance)를 붙이면 이미지가 여러 겹이 되어 kind에 넣을 때 실패할 수 있다
docker build -q --provenance=false -t "$image" .
kind load docker-image "$image" --name ticket-rush

echo "== 배포"
kubectl --context kind-ticket-rush apply -f infra/k8s/namespace.yaml
# DB 계정은 서버의 .env에서 읽는다. 값은 화면과 Git에 남기지 않는다
set -a; . ./.env; set +a
k create secret generic ticket-rush-db --dry-run=client -o yaml --from-env-file=<(
  echo "SPRING_DATASOURCE_URL=jdbc:postgresql://postgres:5432/${POSTGRES_DB}"
  echo "SPRING_DATASOURCE_USERNAME=${POSTGRES_USER}"
  echo "SPRING_DATASOURCE_PASSWORD=${POSTGRES_PASSWORD}"
) | k apply -f -
apps=(ticket-api ticket-consumer)
revision() { k get deployment "$1" -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}' 2>/dev/null || true; }
before=(); for app in "${apps[@]}"; do before+=("$(revision "$app")"); done
kubectl kustomize infra/k8s | sed "s|image: ticket-rush:dev|image: ${image}|" | k apply -f -

# 하나라도 실패하면 둘 다 되돌린다. API와 컨슈머의 버전이 섞이지 않게 한다
# 설정(ConfigMap)은 버전마다 이름이 달라 함께 돌아간다. Secret과 저장된 데이터는 되돌리지 않는다
rollback() {
  echo "== 배포 실패. 이전 버전으로 되돌립니다" >&2
  k get pods >&2
  local i
  for i in "${!apps[@]}"; do
    # 이번에 바뀌지 않은 것까지 되돌리면 더 옛날 버전으로 가므로, 배포 전 번호와 다를 때만 되돌린다
    if [[ -z "${before[i]}" ]]; then echo "${apps[i]}: 이전 버전이 없어 되돌리지 못했습니다" >&2
    elif [[ "$(revision "${apps[i]}")" != "${before[i]}" ]]; then k rollout undo "deployment/${apps[i]}" --to-revision="${before[i]}"; fi
  done
  # 되돌린 직후에는 방금의 실패 표시가 남아 있을 수 있어 몇 번 다시 확인한다
  local app try ok
  for app in "${apps[@]}"; do
    ok=0
    for try in 1 2 3 4 5; do
      if k rollout status "deployment/${app}" --timeout=180s 2>/dev/null; then ok=1; break; fi
      sleep 2
    done
    if (( ! ok )); then echo "== ${app}: 되돌린 뒤에도 정상이 아닙니다. 직접 확인하세요" >&2; exit 2; fi
  done
  echo "== 이전 버전으로 되돌렸습니다. 새 버전은 배포되지 않았습니다" >&2
  exit 1
}
# 실패를 먼저 알아채는 것은 progressDeadlineSeconds(120초)이고, 180초는 그마저 동작하지 않을 때의 상한이다
for app in "${apps[@]}"; do k rollout status "deployment/${app}" --timeout=180s || rollback; done

echo "== 응답 확인"
for _ in $(seq 60); do
  if curl -fs -m 2 http://localhost:30080/actuator/health; then echo; exit 0; fi
  sleep 1
done
echo "60초 안에 API가 응답하지 않았습니다. kubectl -n ticket-rush logs deploy/ticket-api 를 확인하세요." >&2
exit 1
