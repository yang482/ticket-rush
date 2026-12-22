#!/usr/bin/env bash
# 배포 서버에서 현재 커밋을 빌드해 kind에 배포한다 (decisions/012)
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
kubectl kustomize infra/k8s | sed "s|image: ticket-rush:dev|image: ${image}|" | k apply -f -
k rollout status deployment/ticket-api --timeout=180s
k rollout status deployment/ticket-consumer --timeout=180s

echo "== 응답 확인"
for _ in $(seq 60); do
  if curl -fs -m 2 http://localhost:30080/actuator/health; then echo; exit 0; fi
  sleep 1
done
echo "60초 안에 API가 응답하지 않았습니다. kubectl -n ticket-rush logs deploy/ticket-api 를 확인하세요." >&2
exit 1
