#!/usr/bin/env bash
# 클러스터에 Argo CD를 설치한다. 버전을 올릴 때도 VERSION을 바꿔 다시 실행한다 (decisions/012)
# 사용법: bash infra/argocd/install.sh
set -euo pipefail
VERSION=v3.6.7 # Kubernetes 1.37을 지원하는 버전

k() { kubectl --context kind-ticket-rush "$@"; }
k create namespace argocd --dry-run=client -o yaml | k apply -f -
# CRD가 커서 일반 apply로는 들어가지 않는다. 그래서 --server-side를 쓴다
k apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${VERSION}/manifests/install.yaml" > /dev/null
for d in $(k -n argocd get deployment,statefulset -o name); do k -n argocd rollout status "$d" --timeout=300s; done
