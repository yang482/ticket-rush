# ticket-rush

오픈 순간 요청이 몰리는 선착순 티켓 예매를 단계별로 개선하고, 변화를 측정하는 프로젝트.

- **앱:** Redis로 재고를 먼저 확보하고, Kafka로 저장을 응답 뒤로 미뤄 몰리는 요청을 처리한다. [자세히](docs/APP.md)
- **배포:** 별도 서버의 Kubernetes(kind)에 API 2개와 컨슈머 1개를 나눠 띄우고, 배포나 장애 중에도 예매가 안전한지 확인한다. [자세히](docs/K8S.md)

**앱** Java 25 · Spring Boot 4.2 · JPA · PostgreSQL 18 · Redis 8 · Kafka 4.4<br>
**배포** Docker · Kubernetes 1.37 (kind) · GitHub Actions · Argo CD 3.6

| 목표 | 묻는 것 | 상태 |
|---|---|---|
| 1차: Redis와 Kafka | 요청이 몰려도 빠르고 정확하게 팔 수 있나 | 완료 (`v1.0.0`) |
| 2차: Kubernetes | 배포하거나 Pod가 죽어도 예매가 안전한가 | 완료 (`v2.0.0`) |

## 단계별 결과

### 1차: Redis와 Kafka

최대 8000 rps로 요청을 보내 3회 측정한 중앙값이다. 전체 표와 해석은 [RESULTS](docs/RESULTS.md)에 있다.

| 단계 | 재고 | p95 | 초과 판매 | 알게 된 것 |
|---|---|---|---|---|
| 1. DB만 사용 (락 없음) | 1,000 | 1,830ms | 4,367 | 동시에 같은 재고를 읽어 더 팔린다 |
| 1. DB만 사용 (조건부 UPDATE) | 1,000 | 2,368ms | 0 | 정확해졌지만 같은 행의 잠금을 기다려 느리다 |
| 2. Redis 재고 선점 (Lua) | 1,000 | 1.13ms | 0 | 매진 요청이 DB까지 가지 않는다 |
| 2. 위와 같은 방식 | 100,000 | 7,212ms | 0 | DB에 저장할 것이 많으면 다시 느려진다 |
| 3. Kafka 비동기 저장 | 100,000 | 6.59ms | 0 | 응답은 빠르지만 저장이 65초 늦게 끝난다 |
| 4. 배치 500건 저장 | 100,000 | 6.61ms | 0 | 저장이 판매를 따라잡아 대기가 0초가 됐다 |
| 5. 컨슈머 강제 종료 | 100,000 | 6.74ms | 0 | 약 45초 저장이 멈췄지만 유실과 중복 저장은 0이다 |

### 2차: Kubernetes

초당 50건을 보내면서 배포하거나 장애를 낸 결과다. 바꾸기 전후 비교와 질문에 대한 답은 [RESULTS](docs/RESULTS.md#2차-kubernetes)에 있다.

| 실험 | 결과 |
|---|---|
| [21. 배포하고 예매 경로 확인](docs/experiments/k8s/21-k8s-deploy.md) | 예매가 DB까지 저장되고 중복은 0. 배포 직후 요청 1건이 실패했다 |
| [22. 부하 중 배포와 readiness probe](docs/experiments/k8s/22-readiness-probe.md) | 배포 중 실패한 요청이 약 3,000건 중 410건에서 21건으로 줄었다. 유실과 중복 저장은 0 |
| [23. 종료를 늦춰 남은 실패 없애기](docs/experiments/k8s/23-prestop.md) | `preStop`으로 5초 늦추자 배포 중 실패가 0건이 됐다 (3회, 약 9,000건) |
| [24. 뜨지 못하는 버전 배포와 롤백](docs/experiments/k8s/24-broken-rollout.md) | readiness probe가 있으면 실패 0건, 없으면 27~37초 동안 예매가 멈췄다. 되돌리기는 2~3초 |
| [25. 배포 실패를 알아채고 자동으로 되돌리기](docs/experiments/k8s/25-auto-rollback.md) | 약 1분 만에 알아채고 API와 컨슈머를 모두 되돌렸다. 그동안 실패한 예매는 0건 |
| [26. 잘못된 설정까지 되돌리기](docs/experiments/k8s/26-config-rollback.md) | 설정이 함께 돌아가지 않으면 나중에 Pod가 새로 뜰 때 예매가 멈췄다(약 1분). 고친 뒤 0건 |
| [27. API가 죽거나 멈췄을 때의 복구](docs/experiments/k8s/27-api-recovery.md) | 죽으면 약 15초, 멈추면 liveness probe로 약 40초 만에 회복했다. 실패한 예매는 같은 ID로 재시도하면 모두 저장됐다 |
| [28. 컨슈머가 종료됐을 때의 복구](docs/experiments/k8s/28-consumer-recovery.md) | 예매 접수 실패, 유실, 중복 저장 모두 0. 강제 종료 뒤 저장 중단은 45초에서 약 12초로 줄였고, 멈춘 컨슈머도 약 35초에 회복한다 |
| [29. Argo CD로 배포할 때 깨진 버전의 복구](docs/experiments/k8s/29-argocd-recovery.md) | 깨진 버전을 올려도 실패한 예매는 0건. 약 2분 뒤 실패로 표시되지만 되돌리기는 사람이 Git에서 해야 하고, 되돌리면 13~48초에 회복했다 |

## 측정 환경

- 1차(실험 01~20): MacBook Pro 14 한 대에서 서버, DB, k6를 함께 실행했다. [자세한 사양](docs/RESULTS.md#측정-환경)
- 2차(실험 21~): Mac에서 부하를 주고, 별도 서버의 kind에서 앱을 실행한다. [자세한 사양](docs/K8S.md#환경)

## 빠른 실행

JDK 25, Docker, [k6](https://grafana.com/docs/k6/latest/set-up/install-k6/)가 필요하다.

```bash
cp .env.example .env        # 비밀번호 변경
docker compose up -d --wait
./gradlew bootRun           # 8080 포트
```

다른 터미널에서 부하 테스트를 실행한다.

```bash
PEAK_RPS=500 bash load-test/run.sh 01-no-lock
```

예매 방식 선택, 부하 옵션, 장애 실험은 [APP](docs/APP.md#실행)에, Kubernetes 배포는 [K8S](docs/K8S.md#배포)에 있다.

## 문서

| 문서 | 내용 |
|---|---|
| [APP](docs/APP.md) | 앱 구조, 예매 방식, API, 실행 방법 |
| [K8S](docs/K8S.md) | Kubernetes 구성, 환경, 배포 방법 |
| [RESULTS](docs/RESULTS.md) | 1차와 2차 결과, 배운 것, 프로젝트 질문에 대한 답 |
| [GOAL](docs/GOAL.md) | 목표와 완료 기준 |
| [experiments](docs/experiments/README.md) | 실험별 기록 |
| [decisions](docs/decisions/) | 결정과 이유 |
| [LEARNED](docs/LEARNED.md) | 새로 알게 된 것 |
| [RETROSPECTIVE](docs/RETROSPECTIVE.md) | 1차 회고 |
