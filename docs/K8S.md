# Kubernetes 환경 설명과 배포 방법

예매 요청이 들어오는 동안 배포하거나 Pod가 죽어도 예매가 안전한지 확인하기 위한 환경이다. 이렇게 정한 이유는 [decisions/012](decisions/012-k8s-environment.md), 실험 기록은 [experiments/k8s](experiments/k8s/), 용어는 [learned/kubernetes](learned/kubernetes.md)에 있다.

## 구성

```
Mac (k6)
 │
 │  서버의 30080 포트로 접속
 ▼
Service
 │
 │  API 2개 중 하나로 전달
 ▼
API Pod 2개 (워커 1, 워커 2에 하나씩)
 ├─▶ Redis: 재고 확인과 차감
 └─▶ Kafka: 예매 메시지 발행
      │
      ▼
     컨슈머 Pod 1개
      │
      ▼
     PostgreSQL: 예매 저장
```

- 앱은 kind 클러스터(컨트롤 플레인 1, 워커 2)에서, DB, Redis, Kafka는 같은 서버의 Docker Compose에서 돈다.
- API와 컨슈머는 같은 이미지를 쓰고 환경 변수로 역할을 나눈다.

## 환경

처리량과 응답 시간은 비교하지 않는다. 확인하는 것은 요청 실패 수, 유실과 중복, 복구 시간이다.

| 항목 | 개발, 부하 발생 | 배포, 장애 실험 |
|---|---|---|
| 장비 | MacBook Pro 14 (Apple M2 Pro, 10코어, 메모리 16GB) | 별도 PC (Intel Xeon E-2224G, 4코어, 메모리 32GB) |
| CPU 종류 | arm64 | amd64 |
| OS | macOS 27 | Windows 11의 WSL2 Ubuntu 26.04 (메모리 16GB 할당) |
| 실행하는 것 | k6 | kind(앱), Docker Compose(DB, Redis, Kafka) |
| 네트워크 | Wi-Fi | 유선 1Gbps, 같은 내부망 |

## 파일

| 위치 | 역할 |
|---|---|
| `Dockerfile` | 앱을 이미지로 만든다 |
| `infra/kind/cluster.yaml` | 클러스터를 만든다 |
| `infra/k8s/` | 클러스터 안에 앱을 띄운다 (Deployment, Service, ConfigMap) |
| `infra/server/install.sh` | 서버에 Docker Engine, kind, kubectl을 설치한다 |
| `infra/server/compose.yaml` | DB, Redis, Kafka를 클러스터와 같은 네트워크에 연결한다 |
| `infra/live/` | 서버에 배포할 이미지 태그. Argo CD가 이 폴더를 본다 |
| `infra/argocd/` | Argo CD 설치 스크립트와 배포 대상 설정 |
| `infra/server/deploy.sh` | Argo CD 없이 직접 빌드해 배포한다. 이전 실험(22~28)이 쓴다 |
| `.github/workflows/ci.yml` | 테스트하고 이미지를 만들어 GHCR에 올린 뒤 태그 PR을 만든다 |

## 배포

서버(Ubuntu 26.04, amd64)의 리포 폴더에서 실행한다. 처음 한 번만 하는 준비:

```bash
sudo bash infra/server/install.sh
sudo usermod -aG docker "$USER"   # 다시 로그인해야 적용된다
cp .env.example .env              # 비밀번호 변경
kind create cluster --config infra/kind/cluster.yaml --wait 120s
docker compose -f compose.yaml -f infra/server/compose.yaml up -d --wait
```

### Argo CD로 배포 (평소 방법)

처음 한 번은 Argo CD를 설치하고, 이미지와 DB 계정(Secret)이 준비된 뒤 배포 대상을 등록한다. Secret은 Git에 두지 않으며, 아래의 `deploy.sh`를 한 번 실행하면 만들어진다.

```bash
bash infra/argocd/install.sh
kubectl apply -f infra/argocd/application.yaml
```

그다음부터는 서버에 접속하지 않고 Git으로 배포한다.

1. 코드 PR을 병합하면 CI가 이미지를 GHCR에 올리고, `infra/live/kustomization.yaml`의 `newTag`를 그 커밋 해시로 바꾸는 태그 PR을 만든다.
2. 태그 PR을 확인하고 병합한다. 병합하기 전에 새 이미지가 올라오면 같은 PR의 태그가 최신으로 바뀐다.
3. Argo CD가 약 3~4분 안에 변경을 찾아 배포한다. 관리 화면에서 새로고침(Refresh)을 누르면 바로 찾는다. 되돌릴 때는 병합한 태그 PR을 Revert한다.

클러스터를 직접 바꾸면 Argo CD가 Git의 상태로 되돌린다. 다만 Git에 없는 환경 변수를 추가한 것은 알아채지 못했다. 깨진 버전은 약 2분 뒤 실패로 표시할 뿐 스스로 되돌리지 않으며, 그동안 기존 Pod가 요청을 받는다 ([29](experiments/k8s/29-argocd-recovery.md)).

`infra/k8s`의 설정은 태그와 상관없이 병합하면 바로 배포된다. 새 코드가 필요한 설정은 태그와 같은 PR에서 바꾼다.

관리 화면은 외부에 열지 않는다. `kubectl -n argocd port-forward svc/argocd-server 8443:443`을 실행한 장비에서 `https://127.0.0.1:8443`으로 본다.

### 직접 배포

```bash
bash infra/server/deploy.sh
```

Argo CD에 등록한 뒤에는 쓰지 않는다. Argo CD가 Git의 상태로 되돌린다. 현재 커밋을 빌드해 커밋 해시를 이미지 태그로 달고, 앱 Pod만 바꾼다. DB, Redis, Kafka는 재시작하지 않는다. 새 버전이 120초 안에 준비되지 않으면 API와 컨슈머를 모두 이전 버전으로 되돌리고 실패로 끝난다. 다른 장비에서 `http://<서버 주소>:30080`으로 접속하려면 서버의 방화벽에서 TCP 30080을 열어야 한다.

## 테스트와 이미지 빌드 자동화 (CI)

`.github/workflows/ci.yml`이 GitHub가 제공하는 러너에서 실행한다. 서버에는 접속하지 않는다.

| 언제 | 하는 일 |
|---|---|
| PR을 만들거나 푸시할 때 | 테스트 → 이미지가 빌드되는지 확인 |
| `main`에 합쳐질 때 | 테스트 → 이미지 빌드 → GHCR에 `ghcr.io/yang482/ticket-rush:<커밋 해시 7자리>`로 업로드 → 태그 PR 만들기 |

문서, `load-test/`, `infra/`만 바뀌면 실행하지 않는다. 그래서 태그 PR을 병합해도 이미지를 다시 만들지 않는다.

태그 PR을 만들려면 리포지토리 설정의 Actions > General에서 "Allow GitHub Actions to create and approve pull requests"를 켜야 한다.

## 알려진 한계

- 배포 중 요청 실패가 0인 것은 초당 50건에서 확인한 결과다 ([23](experiments/k8s/23-prestop.md)). API 하나가 갑자기 죽으면 약 2초, 멈추면 약 7초 동안 그 Pod로 간 요청이 실패한다. 같은 `requestId`로 재시도하면 저장된다 ([27](experiments/k8s/27-api-recovery.md)).
- `deploy.sh`는 배포가 실패하면 이전 버전과 그때의 설정으로 되돌리지만, DB 계정(Secret)과 저장된 데이터는 되돌리지 않는다 ([25](experiments/k8s/25-auto-rollback.md), [26](experiments/k8s/26-config-rollback.md)). 정상으로 뜨지만 예매만 실패하는 버전은 알아채지 못한다.
- 멈춘 API가 다시 떠서 요청을 받기까지 약 40초 걸린다.
- 컨슈머가 강제 종료되면 약 12초, 멈추면 약 35초 동안 저장이 멈춘다. 예매 접수는 계속되고, 밀린 예매는 다시 시작하면 모두 저장된다. 앱은 응답하지만 저장만 멈춘 경우는 알아채지 못한다 ([28](experiments/k8s/28-consumer-recovery.md)).
- 노드 3개가 모두 서버 한 대 안의 컨테이너다. Pod 장애만 확인하며, 서버 장애에 견딘다고 말할 수 없다.
- DB, Redis, Kafka는 각각 하나다.
