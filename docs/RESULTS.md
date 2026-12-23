# 결과

- [1차: Redis와 Kafka](#1차-redis와-kafka) — 요청이 몰려도 빠르고 정확하게 팔 수 있나 (실험 01~20)
- [2차: Kubernetes](#2차-kubernetes) — 배포하거나 Pod가 죽어도 예매가 안전한가 (실험 21~29)

## 한눈에 보기

### 예매 한 건이 흐르는 길

```
클라이언트
 │
 │  ① POST /api/reservations
 ▼
Service :30080
 │
 │  ② API 2개 중 하나로 전달
 ▼
API
 ├─▶ ③ Redis: 재고 확인과 차감 (매진이면 여기서 끝)
 ├─▶ ④ Kafka: 예매 메시지 발행
 └─▶ ⑤ 클라이언트: 202 "접수됨" 응답

Kafka
 │
 │  ⑥ 최대 500건씩 꺼냄
 ▼
컨슈머
 ├─▶ ⑦ PostgreSQL: 예매 저장, 재고 반영
 └─▶ ⑧ Kafka: 처리 완료(오프셋) 기록
```

응답(⑤)이 먼저 나가고 저장(⑥~⑧)은 따로 진행된다. 그래서 컨슈머가 죽어도 접수는 계속된다. 1차는 이 흐름을 빠르고 정확하게 만들었고, 2차는 배포나 장애 중에도 이어지게 했다. 실행되는 위치는 [K8S](K8S.md#구성)에 있다.

### 무엇이 잘못되면 무엇이 막아 주나

| 상황 | 막아 주는 것 | 담당 | 기록 |
|---|---|---|---|
| 재고보다 더 팔림 | Lua로 재고 확인과 차감을 한 번에 처리 | Redis | [09](experiments/redis-kafka/09-redis-lua.md) |
| 같은 예매를 두 번 받음 | `requestId`와 `ON CONFLICT` | 앱, DB | [18](experiments/redis-kafka/18-consumer-kill.md), [28](experiments/k8s/28-consumer-recovery.md) |
| ③과 ④ 사이에 API가 죽음 | 같은 `requestId`로 재시도하면 다시 발행 | 클라이언트, 앱 | [27](experiments/k8s/27-api-recovery.md), [decisions/011](decisions/011-retry-republish.md) |
| 새 Pod가 아직 준비되지 않음 | readiness probe | Kubernetes | [22](experiments/k8s/22-readiness-probe.md) |
| 내려가는 Pod로 요청이 감 | `preStop` 5초 | Kubernetes | [23](experiments/k8s/23-prestop.md) |
| 뜨지 못하는 버전을 배포 | readiness probe, Git에서 되돌리기(사람) | Kubernetes, Argo CD | [24](experiments/k8s/24-broken-rollout.md), [29](experiments/k8s/29-argocd-recovery.md) |
| 클러스터를 직접 바꿈 | Git의 상태로 자동 복구 (Git에 없는 환경 변수는 제외) | Argo CD | [29](experiments/k8s/29-argocd-recovery.md) |
| 잘못된 설정을 배포 | 내용마다 이름이 다른 ConfigMap | kustomize | [26](experiments/k8s/26-config-rollback.md) |
| 프로세스가 죽음 | 컨테이너 자동 재시작 | Kubernetes | [27](experiments/k8s/27-api-recovery.md), [28](experiments/k8s/28-consumer-recovery.md) |
| 프로세스가 멈춤 | liveness probe | Kubernetes | [27](experiments/k8s/27-api-recovery.md), [28](experiments/k8s/28-consumer-recovery.md) |
| Kafka가 죽은 컨슈머를 오래 기다림 | `session.timeout.ms` 10초 | Kafka | [28](experiments/k8s/28-consumer-recovery.md) |

## 1차: Redis와 Kafka

실험별 상세 기록은 [experiments/redis-kafka](experiments/redis-kafka/)에 있다.

### 단계별 결과

| 단계 | 처리량 | p95 | 초과 판매 | 기록 |
|---|---|---|---|---|
| 1. DB만 사용 (락 없음) | 4,433 req/s | 1,830ms | 수천 건 (중앙값 4,367) | [05](experiments/redis-kafka/05-no-lock-baseline.md) |
| 1. DB만 사용 (조건부 UPDATE) | 3,525 req/s | 2,368ms | 0 | [07](experiments/redis-kafka/07-conditional-update.md) |
| 2. Redis 재고 선점 (DECR) | 3,884 req/s | 2,158ms | 0 | [08](experiments/redis-kafka/08-redis-decr.md) |
| 2. Redis 재고 선점 (Lua) | 7,000 req/s ※ | 1.13ms | 0 | [09](experiments/redis-kafka/09-redis-lua.md) |
| 3. Kafka 비동기 저장 | 7,000 req/s ※ | 1.36ms | 0 | [11](experiments/redis-kafka/11-kafka.md) |
| 4. 파티션/컨슈머/배치 튜닝 | - | - | - | 재고 100000에서 측정 (아래 표) |
| 5. 장애 실험 (컨슈머 종료) | - | - | 0 | 재고 100000에서 측정 (아래 표) |

모든 단계는 같은 조건(PEAK_RPS 8000, 재고 1000)에서 3회 측정한 중앙값이다. 조건과 판단 기준은 [측정 절차](experiments/redis-kafka/README.md#비교-기준-조건)에 있다. 중앙값 차이가 10% 안이면 잡음으로 본다.

※ 8000 rps에서 서버가 포화되지 않아, 처리량은 서버의 한계가 아니라 k6가 보낸 양이다. Redis Lua 방식의 이 장비에서의 한계는 약 14,000~16,000 req/s다 ([10](experiments/redis-kafka/10-redis-lua-limit.md)).

#### 재고 100000 조건 (DB 쓰기가 많을 때)

재고 1000에서는 DB에 저장할 예매가 1000건뿐이라 Kafka의 효과가 드러나지 않는다(11). 재고를 100000으로 늘려 비교했다. 나머지 조건은 위와 같다.

| 방식 | p95 | 측정 중 판매된 수 | 저장 대기 | 초당 저장 수 | 초과 판매 | 기록 |
|---|---|---|---|---|---|---|
| Redis Lua (응답 전 저장) | 7,212ms | 51,290 (절반) | 0초 | 약 1,100 | 0 | [12](experiments/redis-kafka/12-redis-lua-stock100k.md) |
| Kafka (응답 뒤 저장) | 6.59ms | 100,000 (전부) | 65초 | 약 950 | 0 | [13](experiments/redis-kafka/13-kafka-stock100k.md) |
| Kafka + 배치 500 | 6.61ms | 100,000 (전부) | **0초** | 약 6,700 (판매 속도) | 0 | [17](experiments/redis-kafka/17-kafka-batch500-live.md) |

저장 대기는 k6가 끝난 뒤 DB 저장이 모두 끝나기까지 걸린 시간이다. Kafka는 응답을 DB 저장에서 떼어 내 응답 시간을 줄였고, 그 대가로 저장이 늦게 끝났다(13). 저장 속도를 묶은 것은 같은 공연 행의 재고를 건마다 UPDATE하는 잠금이었다(15). 메시지를 500건씩 모아 재고를 한 번에 줄이자 컨슈머가 판매를 따라잡아 저장 대기가 사라졌다(17).

#### 컨슈머 저장 능력 (4단계)

판매 중에는 컨슈머를 멈춰 쌓아 두고, 판매 뒤 10만 건을 처리하는 속도로 쟀다([decisions/009](decisions/009-kafka-tuning.md)). 한 건씩 저장(14·15)은 3회 중앙값, 배치(16)는 크기마다 1회다.

| 설정 | 초당 저장 수 | 기준 대비 | 기록 |
|---|---|---|---|
| 컨슈머 1, 한 건씩 | 1,244 | 1.0배 | [14](experiments/redis-kafka/14-kafka-backlog-baseline.md) |
| 컨슈머 3, 한 건씩 | 1,469 | 1.18배 | [15](experiments/redis-kafka/15-kafka-consumers3.md) |
| 컨슈머 1, 배치 500 | 76,988 | 61.9배 | [16](experiments/redis-kafka/16-kafka-batch.md) |
| 컨슈머 1, 배치 2000 | 100,005 | 80.4배 | [16](experiments/redis-kafka/16-kafka-batch.md) |

컨슈머를 3배로 늘려도 같은 행 잠금 때문에 1.18배에 그쳤다. 잠금 횟수를 줄이는 배치가 훨씬 효과적이었다. 운영 배치 크기는 실패 시 영향과 잠금 시간을 고려해 500으로 정했다.

#### 컨슈머 장애 (5단계)

판매 중(부하 시작 5초 뒤) 컨슈머 프로세스를 멈추고 10초 뒤 다시 띄웠다. API와 컨슈머는 따로 띄운 프로세스다([decisions/010](decisions/010-consumer-failure.md)). 재고 100000, 배치 500, 3회 중앙값이다.

| 종료 방식 | 저장 공백 | 저장 대기 | 유실 | 중복 저장 | 다시 받은 메시지 | p95 | 에러율 | 초과 판매 | 기록 |
|---|---|---|---|---|---|---|---|---|---|
| 장애 없음 | - | 0초 | 0 | 0 | - | 6.61ms | 0% | 0 | [17](experiments/redis-kafka/17-kafka-batch500-live.md) |
| 강제 종료 (`kill -9`) | 45.1초 | 11초 | 0 | 0 | 3회 중 1회 40건 | 6.74ms | 0% | 0 | [18](experiments/redis-kafka/18-consumer-kill.md) |
| 정상 종료 (SIGTERM) | 14.8초 | 0초 | 0 | 0 | 0 | 6.49ms | 0% | 0 | [19](experiments/redis-kafka/19-consumer-term.md) |
| 강제 종료 + 고정 멤버십 | 14.7초 | 0초 | 0 | 0 | 3회 중 1회 37건 | 6.47ms | 0% | 0 | [20](experiments/redis-kafka/20-consumer-kill-static.md) |

저장 공백은 저장 사이의 가장 긴 간격이다. 컨슈머가 멈춰도 API는 에러 없이 계속 접수했고, 다시 뜬 컨슈머가 쌓인 메시지를 모두 저장했다. 강제 종료는 저장 후 오프셋 커밋 전에 죽으면 같은 메시지를 다시 받는데, `ON CONFLICT DO NOTHING`이 건너뛰어 중복 저장은 0이었다. 강제 종료 뒤의 약 45초 대기는 브로커가 죽은 컨슈머를 세션 시간 동안 기다린 것으로, 고정 멤버십(`group.instance.id`)으로 없앨 수 있었다. 고정 멤버십은 ID 관리 부담 등 단점이 더 커서 운영 설정으로 두지 않았다([LEARNED](learned/kafka.md)).

### 측정 환경

모든 수치는 아래 한 대의 PC에서 서버, DB, k6를 함께 실행해 측정했다. 절대 수치보다 같은 조건에서의 전후 차이를 본다.

| 항목 | 값 |
|---|---|
| PC | MacBook Pro 14 (Apple M2 Pro, 10코어: 성능 6 + 효율 4, 메모리 16GB) |
| OS | macOS 27.2 |
| JDK | OpenJDK 25.0.5 |
| Docker | Docker Desktop 29.10 (VM: CPU 10, 메모리 약 4GB) |

### 실험에서 배운 것

실험마다 발견한 것을 한 줄씩 남긴다. 상세 기록은 `docs/experiments`에 둔다.

- **락 없이는 부하가 클수록 초과 판매가 늘었다.** 2000 rps까지 7건이던 초과 판매가 8000 rps에서 3,618건(재고의 3.6배)이 됐다. 응답이 느려질수록 트랜잭션이 겹치는 시간이 길어진다 ([03](experiments/redis-kafka/03-no-lock-limit.md)).
- **같은 장비에서도 회차마다 약 10% 흔들린다.** 그래서 3회 중앙값으로 비교하고, 10% 안의 차이는 잡음으로 본다 ([04](experiments/redis-kafka/04-no-lock-baseline.md)~[06](experiments/redis-kafka/06-no-lock-baseline.md)).
- **조건부 UPDATE는 초과 판매를 0으로 만들었지만 처리량이 20% 줄었다.** 같은 공연 행에 대한 잠금을 기다리기 때문이다 ([07](experiments/redis-kafka/07-conditional-update.md)).
- **Redis를 앞에 두는 것만으로는 효과가 거의 없었다.** DECR 뒤에 매번 DB에 저장하면 병목은 그대로다(+10.2%, 잡음 경계). 매진 요청까지 DB로 가지 않게 Lua로 확인·차감을 한 번에 처리하자 p95가 2초대에서 1ms대로 떨어졌다 ([08](experiments/redis-kafka/08-redis-decr.md), [09](experiments/redis-kafka/09-redis-lua.md)).
- **재고 1000에서는 Kafka의 효과가 보이지 않았다.** 저장할 예매가 적어 DB가 병목이 아니었다. 재고를 100000으로 늘리자 응답 전 저장은 p95 7.2초에 절반만 팔렸고, Kafka는 p95 6.6ms로 모두 팔았다. 대신 저장이 65초 늦게 끝났다 ([11](experiments/redis-kafka/11-kafka.md)~[13](experiments/redis-kafka/13-kafka-stock100k.md)).
- **컨슈머를 3배로 늘려도 저장 속도는 1.18배였다.** 병목은 컨슈머 수가 아니라 같은 행의 잠금이다. 500건씩 모아 재고를 한 번에 줄이자 61.9배가 됐고, 판매와 동시에 저장이 끝났다 ([14](experiments/redis-kafka/14-kafka-backlog-baseline.md)~[17](experiments/redis-kafka/17-kafka-batch500-live.md)).
- **컨슈머가 죽어도 API는 에러 없이 접수했고, 다시 뜬 컨슈머가 모두 저장했다.** 강제 종료는 같은 메시지를 다시 받게 만들었지만 `ON CONFLICT`가 막았다. 강제 종료 뒤 약 45초 대기는 고정 멤버십으로 없앨 수 있었다 ([18](experiments/redis-kafka/18-consumer-kill.md)~[20](experiments/redis-kafka/20-consumer-kill-static.md)).
- **가설이 틀린 경우가 많았다.** 05·06(측정 흔들림), 08(개선 10% 안, 10.2%로 경계), 11(Kafka가 더 빠를 것), 14(쌓아 두고 처리하는 저장 속도), 18(강제 종료 회복 시간)이 예상과 달랐다. 틀린 이유를 따라가며 측정 규칙(중앙값, 10%), 병목(행 잠금), Kafka의 동작(세션 시간)을 알게 됐다. 목록은 [회고](RETROSPECTIVE.md)에 있다.

### 프로젝트 질문에 대한 답

[GOAL](GOAL.md)의 완료 기준에 있는 질문이다.

**왜 DB만으로는 부족했는가? Redis와 Kafka는 각각 무엇을 해결했는가?**
- DB만으로는 정합성과 성능을 함께 얻지 못했다. 락이 없으면 초과 판매가 수천 건 났고, 조건부 UPDATE로 막으면 같은 행의 잠금을 기다려 p95가 2.4초가 됐다 ([05](experiments/redis-kafka/05-no-lock-baseline.md), [07](experiments/redis-kafka/07-conditional-update.md)).
- Redis(Lua)는 **재고 판정**을 DB 밖으로 뺐다. 매진 요청은 DB에 가지 않고, 초과 판매도 Redis에서 막는다. p95 2초대 → 1ms대 ([09](experiments/redis-kafka/09-redis-lua.md)).
- Kafka는 **저장**을 응답 밖으로 뺐다. 판매가 많아 DB 쓰기가 몰려도 응답이 느려지지 않는다. 재고 100000에서 p95 7.2초 → 6.6ms ([12](experiments/redis-kafka/12-redis-lua-stock100k.md), [13](experiments/redis-kafka/13-kafka-stock100k.md)).

**Redis 선점 후 Kafka 발행 전에 서버가 죽으면 어떻게 되는가?**
- Redis에서는 팔렸는데 메시지가 없다. 클라이언트가 같은 `requestId`로 재시도하면 다시 발행해 저장된다. 처음에는 재시도가 발행 없이 202로 끝나 예매가 사라지는 버그가 있었고, 이 질문을 확인하다 찾아 고쳤다 ([decisions/011](decisions/011-retry-republish.md), `KafkaRetryAfterCrashTest`).
- 클라이언트가 재시도하지 않으면 그 재고는 팔리지 않고 남는다(초과 판매는 아님). 정리 작업이나 결과 조회 API로 대응할 수 있지만 구현하지 않았다.

**같은 메시지가 두 번 오면 어떻게 되는가?**
- 한 번만 저장된다. 예매는 `requestId` 유니크 제약을 두고 `INSERT ... ON CONFLICT DO NOTHING`으로 저장하며, 실제로 넣은 수만큼만 재고를 줄인다. 컨슈머 강제 종료 실험에서 40건, 37건을 다시 받았고 모두 건너뛰었다 ([18](experiments/redis-kafka/18-consumer-kill.md), [20](experiments/redis-kafka/20-consumer-kill-static.md)).

**Kafka를 도입하면서 감수한 단점은 무엇인가?**
- **저장이 응답보다 늦다.** 202는 "접수됨"일 뿐이다. 한 건씩 저장할 때는 판매 뒤 65초가 걸렸다(배치로 해소) ([13](experiments/redis-kafka/13-kafka-stock100k.md), [17](experiments/redis-kafka/17-kafka-batch500-live.md)).
- **사용자가 결과를 바로 알 수 없다.** 결과 조회 API는 만들지 않았다 ([decisions/008](decisions/008-kafka-async-save.md)).
- **같은 메시지를 다시 받을 수 있어 저장을 멱등하게 만들어야 한다** ([18](experiments/redis-kafka/18-consumer-kill.md)).
- **컨슈머가 죽으면 그동안 저장이 멈춘다.** 강제 종료는 기본 설정에서 약 45초 ([18](experiments/redis-kafka/18-consumer-kill.md)).
- **Redis와 DB 두 곳에 재고가 있다.** 발행 전 장애처럼 둘이 어긋나는 경우를 따로 다뤄야 한다 ([decisions/011](decisions/011-retry-republish.md)).
- **운영할 구성요소가 늘었다.** 브로커, 토픽, 컨슈머 그룹, DLT. 이 프로젝트는 브로커 1대라 브로커 장애에 대비하지 못한다 ([decisions/010](decisions/010-consumer-failure.md)).

## 2차: Kubernetes

실험별 상세 기록은 [experiments/k8s](experiments/k8s/)에 있다. 별도 서버의 kind에 API 2개와 컨슈머 1개를 띄우고, 다른 장비에서 초당 50건을 보내면서 배포하거나 장애를 냈다([환경](K8S.md#환경)). 처리량과 응답 시간은 비교하지 않았다.

**22~29의 모든 회차에서, 202로 접수한 예매의 유실과 중복 저장은 0이었다.** 아래 표는 그 밖의 차이인 실패한 요청과 회복 시간을 비교한다. 따로 적지 않은 것은 3회 실행한 결과다.

### 배포할 때

| 상황 | 바꾸기 전 | 바꾼 것 | 바꾼 뒤 | 기록 |
|---|---|---|---|---|
| 정상 버전 배포 | 약 3,000건 중 309~481건 실패 | readiness probe | 16~33건 실패 | [22](experiments/k8s/22-readiness-probe.md) |
| 정상 버전 배포 (남은 실패) | 16~33건 실패 | `preStop` 5초 | **0건** | [23](experiments/k8s/23-prestop.md) |
| 뜨지 못하는 버전 배포 | 예매가 27~37초 동안 멈춤 | readiness probe | **0건** | [24](experiments/k8s/24-broken-rollout.md) |
| 배포 실패를 알아채고 되돌리기 | 약 10분 뒤 실패로 표시, 되돌리기는 사람이 함 | `progressDeadlineSeconds` 60초, `deploy.sh`의 자동 되돌리기 | 약 1분 만에 알아채고 22~39초에 되돌림, 실패 0건 (API, 컨슈머 각 1회) | [24](experiments/k8s/24-broken-rollout.md), [25](experiments/k8s/25-auto-rollback.md) |
| 잘못된 설정 배포 후 되돌리기 | 설정은 돌아가지 않아, Pod가 새로 뜰 때 예매가 57.7초 멈춤 (1회) | 내용마다 이름이 다른 ConfigMap | **0건** (1회) | [26](experiments/k8s/26-config-rollback.md) |

Argo CD로 바꾼 뒤에는 되돌리는 방법이 달라졌다 ([29](experiments/k8s/29-argocd-recovery.md), 각 1회).

| | `deploy.sh` | Argo CD |
|---|---|---|
| 실패로 표시되기까지 | 약 1분 (제한 60초) | 약 2분 (제한 120초) |
| 되돌리기 시작 | 스크립트가 바로 | 사람이 Git에서 되돌림 |
| 되돌리기 시작부터 회복까지 (API, 컨슈머) | 22초, 39초 | 28초, 48초 |
| 실패한 예매 | 0건 | 0건 |

Argo CD의 시간은 푸시한 직후 새로고침을 요청해서 잰 값이다. 요청하지 않으면 변경을 찾는 데 3~4분이 더 걸린다. 제한 시간은 이미지를 내려받는 시간 때문에 늘렸다.

### 죽거나 멈췄을 때

API는 2개 중 하나에, 컨슈머는 하나뿐인 Pod에 장애를 냈다. 회복 시간은 API는 다시 요청을 받기까지, 컨슈머는 저장이 다시 시작되기까지다.

| 대상 | 장애 | 실패한 요청 | 바꾸기 전 회복 | 바꾼 것 | 바꾼 뒤 회복 | 기록 |
|---|---|---|---|---|---|---|
| API | Pod 삭제 (정상 종료) | 0건 | 16~19초 | - | - | [27](experiments/k8s/27-api-recovery.md) |
| API | 강제 종료 | 42~53건 | 13~15초 | - | - | [27](experiments/k8s/27-api-recovery.md) |
| API | 멈춤 | 127~159건 | 스스로 회복하지 않음 | liveness probe, 종료 대기 10초 | **38~40초** | [27](experiments/k8s/27-api-recovery.md) |
| 컨슈머 | Pod 삭제 (정상 종료) | 0건 | 13~14초 | - | - | [28](experiments/k8s/28-consumer-recovery.md) |
| 컨슈머 | 강제 종료 | 0건 | 45초 | `session.timeout.ms` 10초 | **11~12초** | [28](experiments/k8s/28-consumer-recovery.md) |
| 컨슈머 | 멈춤 | 0건 | 스스로 회복하지 않음 | liveness probe | **34~35초** | [28](experiments/k8s/28-consumer-recovery.md) |

API의 실패한 요청 수는 liveness probe를 넣어도 줄지 않았다. 실패는 Service에서 빠지기 전에 보낸 요청이고, 이 시간은 readiness probe가 정한다.

### 실험에서 배운 것 (2차)

- **Pod를 2개 띄우는 것만으로는 무중단 배포가 되지 않았다.** 뜰 때는 readiness probe가, 내려갈 때는 `preStop`이 필요했다. 둘을 함께 써서 실패가 0이 됐다 ([22](experiments/k8s/22-readiness-probe.md), [23](experiments/k8s/23-prestop.md)).
- **readiness probe는 깨진 버전이 퍼지는 것도 막았다.** 없으면 앱이 죽는 버전도 배포 성공으로 표시됐고, 정상 Pod가 모두 내려갔다 ([24](experiments/k8s/24-broken-rollout.md)).
- **Kubernetes는 실패한 배포를 스스로 되돌리지 않는다.** 실패로 표시할 뿐이라 되돌리기는 `deploy.sh`에 넣었다 ([25](experiments/k8s/25-auto-rollback.md)).
- **Argo CD도 스스로 되돌리지 않는다.** 대신 무엇을 배포했는지 Git에 남고, 클러스터를 직접 바꿔도 대부분 돌아온다. 이전 설정을 늦게 지우는 옵션(`PruneLast`)은 되돌리기를 약 15분 막아 뺐다 ([29](experiments/k8s/29-argocd-recovery.md)).
- **"되돌렸다"는 표시만으로는 안전하지 않았다.** 설정이 잘못된 채 남아 있었고, 문제는 나중에 Pod가 새로 뜰 때 드러났다 ([26](experiments/k8s/26-config-rollback.md)).
- **죽는 것보다 멈추는 것이 더 위험했다.** 죽은 프로세스는 바로 다시 떴지만, 멈춘 프로세스는 liveness probe가 없으면 그대로 남았다 ([27](experiments/k8s/27-api-recovery.md), [28](experiments/k8s/28-consumer-recovery.md)).
- **앱이 빨리 떠도 저장은 바로 이어지지 않았다.** 컨슈머는 약 11초 만에 떴지만 Kafka가 죽은 컨슈머를 45초 기다렸다. Kubernetes와 Kafka의 설정을 함께 맞춰야 했다 ([28](experiments/k8s/28-consumer-recovery.md)).

### 프로젝트 질문에 대한 답 (2차)

**배포하거나 Pod가 죽어도 예매가 안전한가?**
- **접수한 예매는 안전했다.** 202로 응답한 예매는 모두 한 번만 저장됐다. 1차에서 만든 비동기 저장(Kafka)과 멱등 저장(`requestId`)이 있어서다. 컨슈머가 죽어도 예매는 Kafka에 쌓였고, 다시 받은 메시지는 건너뛰었다 ([28](experiments/k8s/28-consumer-recovery.md)).
- **배포 중에는 실패한 요청도 없었다** (초당 50건 기준) ([23](experiments/k8s/23-prestop.md)).
- **API가 갑자기 죽거나 멈추면 약 2~7초 동안 일부 요청이 실패한다.** 재고만 줄고 저장되지 않은 예매도 2건 있었다. 같은 `requestId`로 재시도한 1,295건은 모두 저장됐다. 2건 중 1건은 재시도를 확인하지 못했다 ([27](experiments/k8s/27-api-recovery.md), [decisions/011](decisions/011-retry-republish.md)).

**확인하지 못한 것은 무엇인가?**
- 서버 장애와 DB, Redis, Kafka 장애. 노드 3개가 서버 한 대 안에 있고, DB, Redis, Kafka는 각각 하나다.
- 정상으로 뜨지만 예매나 저장만 실패하는 경우. probe로는 알아채지 못하며, 오류율과 밀린 메시지 수 같은 지표가 필요하다.
- 요청이 몰릴 때의 배포와 장애. 모두 초당 50건에서 확인했다.

나머지 한계는 [K8S](K8S.md#알려진-한계)에 있다.
