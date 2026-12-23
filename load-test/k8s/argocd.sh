#!/usr/bin/env bash
# run.sh가 부하 중에 실행한다. 깨진 버전을 Git에 푸시하고, Argo CD가 실패로 표시하면 바로 Git에서 되돌린다
# 먼저 실험용 브랜치 test/argocd-broken을 푸시하고, Argo CD가 main 대신 그 브랜치를 보게 해 둔다
# OTHER_TAG는 지금과 다른 정상 이미지의 태그다. 태그를 바꿔야 API와 컨슈머가 모두 새 버전으로 배포된다
set -euo pipefail
action=$1 out=$2; : "${REMOTE:?}"
say() { python3 -c 'import sys, time; print(f"{time.time():.6f}", *sys.argv[1:])' "$@" >> "$out/git.log"; }
refresh() { [[ "${REFRESH:-1}" == 0 ]] || echo 'kubectl -n argocd annotate app ticket-rush argocd.argoproj.io/refresh=normal --overwrite > /dev/null' | "$REMOTE" 2> /dev/null; }

wt=$(mktemp -d); trap 'git worktree remove --force "$wt"' EXIT
git worktree add -q "$wt" test/argocd-broken
sleep 10
if [[ "$action" == argocd-bad-config ]]; then
  sed -i.bak 's/^RESERVATION_STRATEGY=.*/RESERVATION_STRATEGY=wrong-name/' "$wt/infra/k8s/config.env" && rm "$wt/infra/k8s/config.env.bak"
else
  sed -i.bak "s/newTag: .*/newTag: ${OTHER_TAG:?}/" "$wt/infra/live/kustomization.yaml" && rm "$wt/infra/live/kustomization.yaml.bak"
  cat >> "$wt/infra/live/kustomization.yaml" <<EOF
patches:
  - target: { kind: Deployment, name: ticket-${action#argocd-broken-} }
    patch: '[{ "op": "add", "path": "/spec/template/spec/containers/0/args", "value": ["--reservation.strategy=wrong-name"] }]'
EOF
fi
git -C "$wt" commit -qam "test: 깨진 버전 ($action)"; git -C "$wt" push -q origin test/argocd-broken 2> /dev/null
broken=$(git -C "$wt" rev-parse HEAD | cut -c1-7)
say "DEPLOY_START 깨진 버전 푸시 $broken"; refresh
for _ in $(seq 400); do grep -q "APP $broken .* Degraded" "$out/server.log" && break; sleep 1; done
# 설정 실험은 Pod를 하나 지운 뒤의 상태까지 본다
[[ "$action" != argocd-bad-config ]] || sleep 40
git -C "$wt" revert --no-edit HEAD > /dev/null; git -C "$wt" push -q origin test/argocd-broken 2> /dev/null
say "ROLLBACK_START 되돌리는 커밋 푸시 $(git -C "$wt" rev-parse HEAD | cut -c1-7)"; refresh
