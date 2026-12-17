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
| 4. 파티션/컨슈머/배치 튜닝 | | | | |
| 5. 장애 실험 | | | | |

모든 단계는 같은 조건(PEAK_RPS 8000, 재고 1000)에서 3회 측정한 중앙값이다. 조건과 판단 기준은 [측정 절차](docs/experiments/README.md#비교-기준-조건)에 있다. 중앙값 차이가 10% 안이면 잡음으로 본다.

※ 8000 rps에서 서버가 포화되지 않아, 처리량은 서버의 한계가 아니라 k6가 보낸 양이다. Redis Lua 방식의 이 장비에서의 한계는 약 14,000~16,000 req/s다 ([10](docs/experiments/10-redis-lua-limit.md)).

### 재고 100000 조건 (DB 쓰기가 많을 때)

재고 1000에서는 DB에 저장할 예매가 1000건뿐이라 Kafka의 효과가 드러나지 않는다(11). 재고를 100000으로 늘려 비교했다. 나머지 조건은 위와 같다.

| 방식 | p95 | 측정 중 판매된 수 | 저장 대기 | 초당 저장 수 | 초과 판매 | 기록 |
|---|---|---|---|---|---|---|
| Redis Lua (응답 전 저장) | 7,212ms | 51,290 (절반) | 0초 | 약 1,100 | 0 | [12](docs/experiments/12-redis-lua-stock100k.md) |
| Kafka (응답 뒤 저장) | 6.59ms | 100,000 (전부) | 65초 | 약 950 | 0 | [13](docs/experiments/13-kafka-stock100k.md) |

저장 대기는 k6가 끝난 뒤 DB 저장이 모두 끝나기까지 걸린 시간이다. Kafka는 응답을 DB 저장에서 떼어 내 응답 시간을 줄였고, 그 대가로 저장이 늦게 끝난다. 초당 저장 수는 두 방식이 비슷하다. 같은 공연 행의 재고를 차례로 UPDATE하는 것이 저장 속도를 묶는 것으로 보인다(추정).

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

예매 방식은 서버를 띄울 때 `RESERVATION_STRATEGY=no-lock ./gradlew bootRun`처럼 고른다. 실험 이름은 `번호-방식`으로 시작해야 하며, 서버 방식과 다르면 `run.sh`가 실행을 멈춘다.

`db/init`은 DB 볼륨이 비어 있을 때만 실행된다. 스키마를 바꿨다면 `docker compose down -v`로 DB 데이터를 지우고 다시 띄운다.

## API

`POST /api/reservations`

`requestId`는 클라이언트가 요청마다 만드는 UUID다. 같은 값으로 재시도하면 같은 예매로 처리한다.

```json
{ "requestId": "3f1c2b4e-8a5d-4c7e-9b1a-2d6e8f0a1b3c", "eventId": 1, "userId": 123 }
```

| 응답 | 의미 |
|---|---|
| 201 | 예매 성공. 응답 본문은 `{ "requestId": "..." }` |
| 400 | 필수 값 누락 |
| 409 | 매진 |
