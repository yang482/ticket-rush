# 새로 알게 된 것: CI/CD

## Argo CD로 배포 실패 알림을 받는 방법

2026-12-24 · 관련: `docs/experiments/k8s/29-argocd-recovery.md`

**이 프로젝트에는 적용하지 않았다.** 혼자 쓰는 환경이라 알림을 받을 곳이 마땅치 않다. 아래는 문서를 보고 정리한 것이고, 직접 확인하지 않았다. 지금은 Argo CD 관리 화면에서 배포가 성공했는지 직접 본다.

Argo CD는 깨진 버전을 스스로 되돌리지 않으므로 사람이 늦게 알수록 복구도 늦어진다. Argo CD에 들어 있는 알림 기능(Notifications)을 쓰면 배포 상태가 바뀔 때 메시지를 받을 수 있다.

| 수단 | 준비할 것 | 특징 |
|---|---|---|
| Slack | 워크스페이스, Slack 앱, 봇 토큰 | 팀 채널에서 함께 본다 |
| Telegram | 봇, 봇 토큰 | 휴대폰으로 받기 편하다 |
| 이메일 | SMTP 계정 | 새 앱이 필요 없지만 늦게 보기 쉽다 |
| GitHub | GitHub App | 커밋에 배포 결과를 표시한다. 바로 알아채기에는 약하다 |
| 웹훅 | 받을 주소 | Discord처럼 전용 지원이 없는 곳에도 보낸다. 메시지 형식을 직접 적는다 |

이 밖에 Teams, Google Chat, PagerDuty, Opsgenie 등을 지원한다.

받을 상황은 미리 준비된 조건(trigger)에서 고른다.

| 조건 | 알리는 때 |
|---|---|
| `on-health-degraded` | 배포한 앱이 비정상(`Degraded`)이 됐을 때. 29번의 깨진 버전이 여기에 해당한다 |
| `on-sync-failed` | Git의 내용을 클러스터에 반영하지 못했을 때 |
| `on-deployed` | 반영이 끝나고 앱도 정상일 때 |

- **적용하는 순서:** 보낼 곳과 메시지를 ConfigMap `argocd-notifications-cm`에 적고, `application.yaml`에 어떤 조건을 어디로 보낼지 주석(annotation)으로 단다.
- **토큰과 웹훅 주소는 비밀값이다.** Git에 올리지 않고 Secret `argocd-notifications-secret`에 넣는다.
- **서버의 포트를 새로 열지 않아도 된다.** 서버에서 밖으로 보내기만 한다.
- **알림이 와도 되돌리는 것은 사람이다.** 알아채는 시간만 줄어든다.

공식 문서: [Notifications](https://argo-cd.readthedocs.io/en/stable/operator-manual/notifications/), [지원하는 곳](https://argo-cd.readthedocs.io/en/stable/operator-manual/notifications/services/overview/), [준비된 조건](https://argo-cd.readthedocs.io/en/stable/operator-manual/notifications/catalog/)

## Argo CD가 이전 설정을 언제 지우나: prune, `PruneLast`, `Prune=false`

2026-12-23 · 관련: `docs/experiments/k8s/29-argocd-recovery.md`, `infra/k8s/kustomization.yaml`, `infra/argocd/application.yaml`

prune은 Git에서 사라진 것을 클러스터에서도 지우는 동작이다. 우리 설정(ConfigMap)은 내용이 바뀌면 이름도 바뀌므로, 설정을 고칠 때마다 이전 것이 지울 대상이 된다.

| 방법 | 이전 설정을 지우는 때 | 새 버전이 깨지면 |
|---|---|---|
| 기본 prune | 배포하면서. 새 버전이 정상인지 기다리지 않는다 | 기존 Pod가 다시 뜰 때 읽을 설정이 없다 (문서 기준, 실험 안 함) |
| `PruneLast` | 새 버전이 모두 정상이 된 뒤 | 정상이 되기를 기다리느라 되돌리는 커밋이 약 15분 막혔다 (실험 29) |
| `Prune=false` (지금) | 지우지 않는다 | 이전 설정이 남아 있어 바로 되돌아간다. 대신 조금씩 쌓인다 |

- **떠 있는 Pod는 설정이 지워져도 바로 멈추지 않는다.** 설정은 컨테이너가 시작할 때 환경 변수로 들어간다. 앱이 죽거나 Pod를 옮겨 다시 뜰 때 문제가 드러난다.
- **Argo CD는 한 앱에 배포 작업을 하나씩만 한다.** 앞의 작업이 끝나지 않으면 되돌리는 커밋도 기다린다.
- **지울 것이 있을 때만 나타나는 문제다.** 이미지 태그만 바뀌면 지울 설정이 없어 `PruneLast`여도 막히지 않았다.
- **전체는 `prune: true`로 두고 설정에만 `Prune=false`를 붙였다.** prune을 모두 끄면 Git에서 지운 Deployment나 Service도 클러스터에 남는다.

공식 문서: [Sync Options](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-options/)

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
