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
| `infra/server/deploy.sh` | 이미지 빌드부터 배포, 응답 확인까지 한다 |
| `.github/workflows/ci.yml` | 테스트하고 이미지를 만들어 GHCR에 올린다 |

## 배포

서버(Ubuntu 26.04, amd64)의 리포 폴더에서 실행한다. 처음 한 번만 하는 준비:

```bash
sudo bash infra/server/install.sh
sudo usermod -aG docker "$USER"   # 다시 로그인해야 적용된다
cp .env.example .env              # 비밀번호 변경
kind create cluster --config infra/kind/cluster.yaml --wait 120s
docker compose -f compose.yaml -f infra/server/compose.yaml up -d --wait
```

배포할 때마다:

```bash
bash infra/server/deploy.sh
```

현재 커밋을 빌드해 커밋 해시를 이미지 태그로 달고, 앱 Pod만 바꾼다. DB, Redis, Kafka는 재시작하지 않는다. 새 버전이 60초 안에 준비되지 않으면 API와 컨슈머를 모두 이전 버전으로 되돌리고 실패로 끝난다. 다른 장비에서 `http://<서버 주소>:30080`으로 접속하려면 서버의 방화벽에서 TCP 30080을 열어야 한다.

## 테스트와 이미지 빌드 자동화 (CI)

`.github/workflows/ci.yml`이 GitHub가 제공하는 러너에서 실행한다. 서버에는 접속하지 않는다.

| 언제 | 하는 일 |
|---|---|
| PR을 만들거나 푸시할 때 | 테스트 → 이미지가 빌드되는지 확인 |
| `main`에 합쳐질 때 | 테스트 → 이미지 빌드 → GHCR에 `ghcr.io/yang482/ticket-rush:<커밋 해시 7자리>`로 업로드 |

문서나 `load-test/`만 바뀌면 실행하지 않는다. 배포는 아직 이 이미지를 쓰지 않고, 서버에서 `deploy.sh`가 직접 빌드한다.

## 알려진 한계

- 배포 중 요청 실패가 0인 것은 초당 50건에서 확인한 결과다 ([23](experiments/k8s/23-prestop.md)). API 하나가 갑자기 죽으면 약 2초, 멈추면 약 7초 동안 그 Pod로 간 요청이 실패한다. 같은 `requestId`로 재시도하면 저장된다 ([27](experiments/k8s/27-api-recovery.md)).
- `deploy.sh`는 배포가 실패하면 이전 버전과 그때의 설정으로 되돌리지만, DB 계정(Secret)과 저장된 데이터는 되돌리지 않는다 ([25](experiments/k8s/25-auto-rollback.md), [26](experiments/k8s/26-config-rollback.md)). 정상으로 뜨지만 예매만 실패하는 버전은 알아채지 못한다.
- 멈춘 API가 다시 떠서 요청을 받기까지 약 40초 걸린다.
- 컨슈머가 강제 종료되면 약 12초, 멈추면 약 35초 동안 저장이 멈춘다. 예매 접수는 계속되고, 밀린 예매는 다시 시작하면 모두 저장된다. 앱은 응답하지만 저장만 멈춘 경우는 알아채지 못한다 ([28](experiments/k8s/28-consumer-recovery.md)).
- 노드 3개가 모두 서버 한 대 안의 컨테이너다. Pod 장애만 확인하며, 서버 장애에 견딘다고 말할 수 없다.
- DB, Redis, Kafka는 각각 하나다.
