# ticket-rush

오픈 순간 요청이 몰리는 선착순 티켓 예매를 단계별로 개선하고, 변화를 측정하는 프로젝트.

Java 25 · Spring Boot 4.2 · JPA · PostgreSQL 18 · Redis 8 · Kafka 4.4

## 단계별 결과

| 단계 | 처리량 | p95 | 초과 판매 | 기록 |
|---|---|---|---|---|
| 1. DB만 사용 (락 없음) | 4,433 req/s | 1,830ms | 수천 건 (중앙값 4,367) | [05](docs/experiments/05-no-lock-baseline.md) |
| 1. DB만 사용 (조건부 UPDATE) | 3,525 req/s | 2,368ms | 0 | [07](docs/experiments/07-conditional-update.md) |
| 2. Redis 재고 선점 (DECR) | 3,884 req/s | 2,158ms | 0 | [08](docs/experiments/08-redis-decr.md) |
| 2. Redis 재고 선점 (Lua) | 7,000 req/s ※ | 1.13ms | 0 | [09](docs/experiments/09-redis-lua.md) |
| 3. Kafka 비동기 저장 | 7,000 req/s ※ | 1.36ms | 0 | [11](docs/experiments/11-kafka.md) |
| 4. 파티션/컨슈머/배치 튜닝 | - | - | - | 재고 100000에서 측정 (아래 표) |
| 5. 장애 실험 (컨슈머 종료) | - | - | 0 | 재고 100000에서 측정 (아래 표) |

모든 단계는 같은 조건(PEAK_RPS 8000, 재고 1000)에서 3회 측정한 중앙값이다. 조건과 판단 기준은 [측정 절차](docs/experiments/README.md#비교-기준-조건)에 있다. 중앙값 차이가 10% 안이면 잡음으로 본다.

※ 8000 rps에서 서버가 포화되지 않아, 처리량은 서버의 한계가 아니라 k6가 보낸 양이다. Redis Lua 방식의 이 장비에서의 한계는 약 14,000~16,000 req/s다 ([10](docs/experiments/10-redis-lua-limit.md)).

### 재고 100000 조건 (DB 쓰기가 많을 때)

재고 1000에서는 DB에 저장할 예매가 1000건뿐이라 Kafka의 효과가 드러나지 않는다(11). 재고를 100000으로 늘려 비교했다. 나머지 조건은 위와 같다.

| 방식 | p95 | 측정 중 판매된 수 | 저장 대기 | 초당 저장 수 | 초과 판매 | 기록 |
|---|---|---|---|---|---|---|
| Redis Lua (응답 전 저장) | 7,212ms | 51,290 (절반) | 0초 | 약 1,100 | 0 | [12](docs/experiments/12-redis-lua-stock100k.md) |
| Kafka (응답 뒤 저장) | 6.59ms | 100,000 (전부) | 65초 | 약 950 | 0 | [13](docs/experiments/13-kafka-stock100k.md) |
| Kafka + 배치 500 | 6.61ms | 100,000 (전부) | **0초** | 약 6,700 (판매 속도) | 0 | [17](docs/experiments/17-kafka-batch500-live.md) |

저장 대기는 k6가 끝난 뒤 DB 저장이 모두 끝나기까지 걸린 시간이다. Kafka는 응답을 DB 저장에서 떼어 내 응답 시간을 줄였고, 그 대가로 저장이 늦게 끝났다(13). 저장 속도를 묶은 것은 같은 공연 행의 재고를 건마다 UPDATE하는 잠금이었다(15). 메시지를 500건씩 모아 재고를 한 번에 줄이자 컨슈머가 판매를 따라잡아 저장 대기가 사라졌다(17).

### 컨슈머 저장 능력 (4단계)

판매 중에는 컨슈머를 멈춰 쌓아 두고, 판매 뒤 10만 건을 처리하는 속도로 쟀다([decisions/009](docs/decisions/009-kafka-tuning.md)). 한 건씩 저장(14·15)은 3회 중앙값, 배치(16)는 크기마다 1회다.

| 설정 | 초당 저장 수 | 기준 대비 | 기록 |
|---|---|---|---|
| 컨슈머 1, 한 건씩 | 1,244 | 1.0배 | [14](docs/experiments/14-kafka-backlog-baseline.md) |
| 컨슈머 3, 한 건씩 | 1,469 | 1.18배 | [15](docs/experiments/15-kafka-consumers3.md) |
| 컨슈머 1, 배치 500 | 76,988 | 61.9배 | [16](docs/experiments/16-kafka-batch.md) |
| 컨슈머 1, 배치 2000 | 100,005 | 80.4배 | [16](docs/experiments/16-kafka-batch.md) |

컨슈머를 3배로 늘려도 같은 행 잠금 때문에 1.18배에 그쳤다. 잠금 횟수를 줄이는 배치가 훨씬 효과적이었다. 운영 배치 크기는 실패 시 영향과 잠금 시간을 고려해 500으로 정했다.

### 컨슈머 장애 (5단계)

판매 중(부하 시작 5초 뒤) 컨슈머 프로세스를 멈추고 10초 뒤 다시 띄웠다. API와 컨슈머는 따로 띄운 프로세스다([decisions/010](docs/decisions/010-consumer-failure.md)). 재고 100000, 배치 500, 3회 중앙값이다.

| 종료 방식 | 저장 공백 | 저장 대기 | 유실 | 중복 저장 | 다시 받은 메시지 | p95 | 에러율 | 초과 판매 | 기록 |
|---|---|---|---|---|---|---|---|---|---|
| 장애 없음 | - | 0초 | 0 | 0 | - | 6.61ms | 0% | 0 | [17](docs/experiments/17-kafka-batch500-live.md) |
| 강제 종료 (`kill -9`) | 45.1초 | 11초 | 0 | 0 | 3회 중 1회 40건 | 6.74ms | 0% | 0 | [18](docs/experiments/18-consumer-kill.md) |
| 정상 종료 (SIGTERM) | 14.8초 | 0초 | 0 | 0 | 0 | 6.49ms | 0% | 0 | [19](docs/experiments/19-consumer-term.md) |
| 강제 종료 + 고정 멤버십 | 14.7초 | 0초 | 0 | 0 | 3회 중 1회 37건 | 6.47ms | 0% | 0 | [20](docs/experiments/20-consumer-kill-static.md) |

저장 공백은 저장 사이의 가장 긴 간격이다. 컨슈머가 멈춰도 API는 에러 없이 계속 접수했고, 다시 뜬 컨슈머가 쌓인 메시지를 모두 저장했다. 강제 종료는 저장 후 오프셋 커밋 전에 죽으면 같은 메시지를 다시 받는데, `ON CONFLICT DO NOTHING`이 건너뛰어 중복 저장은 0이었다. 강제 종료 뒤의 약 45초 대기는 브로커가 죽은 컨슈머를 세션 시간 동안 기다린 것으로, 고정 멤버십(`group.instance.id`)으로 없앨 수 있었다. 고정 멤버십은 ID 관리 부담 등 단점이 더 커서 운영 설정으로 두지 않았다([LEARNED](docs/LEARNED.md)).

## 측정 환경

모든 수치는 아래 한 대의 PC에서 서버, DB, k6를 함께 실행해 측정했다. 절대 수치보다 같은 조건에서의 전후 차이를 본다.

| 항목 | 값 |
|---|---|
| PC | MacBook Pro 14 (Apple M2 Pro, 10코어: 성능 6 + 효율 4, 메모리 16GB) |
| OS | macOS 27.2 |
| JDK | OpenJDK 25.0.5 |
| Docker | Docker Desktop 29.10 (VM: CPU 10, 메모리 약 4GB) |

## 실험에서 배운 것

실험이 끝날 때마다 발견한 문제와 결과를 한 항목씩 추가한다. 상세 기록은 `docs/experiments`에 둔다.

## 실행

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

측정 절차(워밍업, 회차, 결과 옮기기)는 [`docs/experiments/README.md`](docs/experiments/README.md)를 따른다.

`run.sh`의 주요 옵션:

| 환경 변수 | 기본값 | 의미 |
|---|---|---|
| `PEAK_RPS` | 500 | 최대 요청 속도. 결과 표는 8000 |
| `MAX_VUS` | 2000 | 최대 가상 사용자. 결과 표는 8000 |
| `STOCK` | 1000 | 회차마다 초기화하는 재고 |
| `BACKLOG` | 0 | `1`이면 kafka 방식에서 판매 중 컨슈머를 멈추고, 판매 뒤 쌓인 메시지를 처리하는 속도를 잰다 |
| `ON_LOAD_START` | (없음) | 측정 부하와 동시에 실행할 명령. 장애 실험용 |

예매 방식은 서버를 띄울 때 `RESERVATION_STRATEGY=no-lock ./gradlew bootRun`처럼 고른다. 실험 이름은 `번호-방식`으로 시작해야 하며, 서버 방식과 다르면 `run.sh`가 실행을 멈춘다.

kafka 방식의 튜닝 값은 서버 환경 변수로 바꾼다: `RESERVATION_KAFKA_PARTITIONS`, `RESERVATION_KAFKA_CONSUMERS`, `RESERVATION_KAFKA_BATCHSIZE` (기본 모두 1. 결과 표의 배치 500은 `RESERVATION_KAFKA_BATCHSIZE=500`).

```bash
# 예: 재고 100000, 배치 500 (17)
RESERVATION_STRATEGY=kafka RESERVATION_KAFKA_BATCHSIZE=500 ./gradlew bootRun
STOCK=100000 PEAK_RPS=8000 MAX_VUS=8000 bash load-test/run.sh 17-kafka-batch500-live
```

장애 실험(5단계)은 API와 컨슈머를 따로 띄운다 ([decisions/010](docs/decisions/010-consumer-failure.md)).

```bash
./gradlew bootJar
# API 프로세스 (8080, 컨슈머 꺼짐)
RESERVATION_STRATEGY=kafka SPRING_KAFKA_LISTENER_AUTOSTARTUP=false java -jar build/libs/ticket-rush-0.0.1-SNAPSHOT.jar
# 다른 터미널: 컨슈머 프로세스 (8081, 배치 500). INSTANCE_ID=consumer-1 을 앞에 붙이면 고정 멤버십
bash load-test/consumer.sh start
# 부하 5초 뒤 컨슈머를 강제 종료(SIGNAL=KILL) 또는 정상 종료(SIGNAL=TERM)하고 10초 뒤 다시 띄운다
STOCK=100000 PEAK_RPS=8000 MAX_VUS=8000 ON_LOAD_START="SIGNAL=KILL bash load-test/faults/stop-consumer.sh" \
  bash load-test/run.sh 18-kafka-consumer-kill
bash load-test/consumer.sh stop   # 끝나면 컨슈머 프로세스 종료
```

`db/init`은 DB 볼륨이 비어 있을 때만 실행된다. 스키마를 바꿨다면 `docker compose down -v`로 DB 데이터를 지우고 다시 띄운다.

## API

`POST /api/reservations`

`requestId`는 클라이언트가 요청마다 만드는 UUID다. 같은 값으로 재시도하면 같은 예매로 처리한다.

```json
{ "requestId": "3f1c2b4e-8a5d-4c7e-9b1a-2d6e8f0a1b3c", "eventId": 1, "userId": 123 }
```

| 응답 | 의미 |
|---|---|
| 201 | 예매 성공(저장까지 끝남). 응답 본문은 `{ "requestId": "..." }` |
| 202 | 예매 접수(kafka 방식). 재고는 확보됐고 저장은 컨슈머가 이어서 한다. 응답 본문은 같다 |
| 400 | 필수 값 누락 |
| 409 | 매진 |
