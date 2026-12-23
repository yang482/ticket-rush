# 새로 알게 된 것: CI/CD

## Argo CD와 쿠버네티스의 역할, `kustomization.yaml`이라는 약속

2026-12-23 · 관련: `infra/argocd/application.yaml`, `infra/live/kustomization.yaml`, `docs/K8S.md`

```
Git ─▶ Argo CD ─▶ 쿠버네티스 ─▶ Pod
```

| | 하는 일 |
|---|---|
| Argo CD | Git을 보고, 바뀐 내용을 쿠버네티스에 전달한다. `deploy.sh`가 하던 `kubectl apply`를 대신한다 |
| 쿠버네티스 | 전달받은 대로 Pod를 띄우고, 죽으면 다시 띄운다 |

- **Argo CD도 쿠버네티스 위에서 도는 앱이다.** 우리 앱과 같은 클러스터에 Pod로 떠 있고, 네임스페이스(`argocd`)만 다르다.
- **Argo CD가 멈춰도 떠 있는 앱은 계속 돈다.** Pod를 관리하는 것은 쿠버네티스다. 새 배포만 되지 않는다.

어떤 파일을 배포할지는 이렇게 이어진다.

```
infra/argocd/application.yaml       spec.source.path: infra/live
 │
 ▼
infra/live/kustomization.yaml       이미지 태그를 정한다. resources: ../k8s
 │
 ▼
infra/k8s/kustomization.yaml        api.yaml, consumer.yaml, config.env 등을 모은다
```

- **`kustomization.yaml`은 kustomize가 정한 이름이다.** 폴더를 주면 이 파일을 시작점으로 쓴다. Argo CD는 폴더에 이 파일이 있으면 kustomize로 처리한다.
- **쿠버네티스는 이 파일을 모른다.** 다 합쳐진 결과(Deployment, Service 등)만 받는다.
- **다른 파일과 폴더의 이름은 자유다.** 쿠버네티스는 파일 이름이 아니라 안에 적힌 `kind`를 본다.
