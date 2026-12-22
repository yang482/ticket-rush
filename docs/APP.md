# 앱 설명과 실행 방법

## 요청 흐름

`RESERVATION_STRATEGY=kafka`일 때의 흐름이다.

```
클라이언트 ─ POST /api/reservations ─▶ API ─▶ Redis: 재고 확인과 차감 (Lua)
                                       │
                                       ├─ 매진이면 409
                                       └─ Kafka에 발행 후 202 ─▶ 컨슈머 ─▶ PostgreSQL에 저장
```

API와 컨슈머는 같은 앱이다. 기본은 한 프로세스에서 함께 돌고, 설정으로 나눠 띄울 수 있다 ([decisions/010](decisions/010-consumer-failure.md)).

## 예매 방식

서버를 띄울 때 환경 변수 `RESERVATION_STRATEGY`로 하나를 고른다 ([decisions/001](decisions/001-reservation-strategy-switching.md)).

| 값 | 방식 | 성공 응답 |
|---|---|---|
| `no-lock` (기본) | DB에서 재고를 읽고 줄인다. 초과 판매를 재현하는 기준점이다 | 201 |
| `conditional-update` | 재고 확인과 차감을 한 UPDATE로 처리한다 | 201 |
| `redis` | Redis DECR로 재고를 먼저 확보하고 DB에 저장한다 | 201 |
| `redis-lua` | 재고 확인과 차감을 Lua 스크립트 한 번으로 처리하고 DB에 저장한다 | 201 |
| `kafka` | 재고 확보는 `redis-lua`와 같고, 저장은 Kafka로 넘긴다 | 202 |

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

측정 절차(워밍업, 회차, 결과 옮기기)는 [`experiments/redis-kafka/README.md`](experiments/redis-kafka/README.md)를 따른다.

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

장애 실험(5단계)은 API와 컨슈머를 따로 띄운다 ([decisions/010](decisions/010-consumer-failure.md)).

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
