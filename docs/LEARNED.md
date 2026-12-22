# 새로 알게 된 것

작업하면서 처음 알게 된 것만 짧게 남긴다. 최신 항목을 위에 둔다.

## Kubernetes 기본 용어: 클러스터, 노드, Pod, Service

2026-12-22 · 관련: `docs/decisions/012-k8s-environment.md`

클러스터는 서버 묶음, 노드는 서버, Pod는 서버에서 도는 앱, Service는 Pod들 앞의 고정 주소 겸 분배기다.

| 용어 | 뜻 | 이 프로젝트 |
|---|---|---|
| 클러스터 | k8s가 관리하는 노드 묶음 | `ticket-rush` |
| 노드 | 클러스터에 속한 서버 한 대 | 3개 |
| 컨트롤 플레인 | Pod를 어디에 띄울지 정하고 상태를 관리하는 노드 | 1개 |
| 워커 | 앱 Pod가 실행되는 노드 | 2개 |
| Pod | 앱이 실행되는 가장 작은 단위. 보통 앱 컨테이너 하나가 들어간다 | API, 컨슈머 (예정) |
| Deployment | Pod를 몇 개 유지할지 선언한다. 죽으면 새로 만들고, 새 버전으로 차례로 바꾼다 | API 2개, 컨슈머 1개 (예정) |
| Service | Pod들 앞의 고정 주소. 준비된 Pod로 연결을 나눈다 | API 앞에 하나 (예정) |
| NodePort | Service를 노드의 포트로 여는 방식 | 30080 |
| 매니페스트 | 원하는 상태를 적은 YAML 파일 | `infra/` |
| kind | Docker 컨테이너 하나를 노드 한 대처럼 써서 클러스터를 만드는 도구 (Kubernetes IN Docker) | 서버 한 대에 노드 3개 |

헷갈렸던 것:

- **워커 노드와 Pod는 다르다.** 노드는 서버이고 Pod는 그 안에서 실행된다. 노드 하나에 Pod가 여러 개 들어간다. Pod가 죽으면 그 앱만 새로 뜨고, 노드가 죽으면 그 안의 Pod가 모두 멈춘다. 그래서 API 2개를 서로 다른 워커에 나눠 둔다.
- **Service는 게이트웨이가 아니라 클러스터 안의 로드밸런서에 가깝다.** Service는 IP와 포트만 보고 나눈다. 도메인이나 URL 경로로 나누는 것은 게이트웨이(Gateway, Ingress)이고, 보통 게이트웨이 → Service → Pod 순서로 놓는다.
- **Service는 요청이 아니라 연결 단위로 나눈다.** 클라이언트가 연결을 재사용하면 요청이 한 Pod로 몰릴 수 있다.
- **Pod는 새로 만들어지면 이름과 IP가 바뀐다.** 그래서 Pod에 직접 접속하지 않고 Service를 거친다.

## `ON CONFLICT`가 없는 DB에서 중복 저장 막기

2026-12-18 · 관련: `docs/experiments/18-consumer-kill.md`, `BatchReservationSaver`, `ReservationSaver`

Kafka는 같은 메시지를 다시 보낼 수 있다(최소 한 번 전달). 18에서 컨슈머가 저장 후 오프셋 커밋 전에 죽어 40건을 다시 받았고, Postgres의 `INSERT ... ON CONFLICT DO NOTHING`이 건너뛰었다. 이 기능이 없는 DB라면 다음 방법이 있다.

| 방법 | 예 | 장점 | 단점 |
|---|---|---|---|
| DB별 같은 기능 | MySQL `INSERT IGNORE` / `ON DUPLICATE KEY UPDATE`, Oracle·SQL Server `MERGE` | 지금 코드와 같은 구조로 한 번에 처리된다 | DB마다 문법이 다르다. `INSERT IGNORE`는 중복 말고 다른 오류(값 잘림 등)까지 경고로 넘길 수 있다 |
| 유니크 제약 + 예외 잡기 | 지금의 `ReservationSaver`(한 건씩 저장) | DB와 상관없다 | 배치에서는 한 건이 실패하면 트랜잭션 전체가 롤백된다. 중복을 빼고 다시 시도하거나 한 건씩으로 나눠 다시 저장해야 한다 |
| 먼저 조회해 이미 있는 것 빼기 | `SELECT request_id ... WHERE request_id IN (...)` 후 없는 것만 INSERT | DB와 상관없고 배치에도 쓸 수 있다 | 조회와 INSERT 사이에 다른 컨슈머가 넣으면 여전히 충돌한다. 유니크 제약을 함께 둬야 한다. 쿼리가 하나 늘어난다 |
| 처리한 메시지 기록 테이블 | `processed_message(message_id PK)`에 같은 트랜잭션에서 먼저 INSERT | 예매 테이블에 유니크 키를 둘 수 없을 때도 쓴다. 저장 외의 처리(알림 등)도 한 번만 하게 만들 수 있다 | 테이블과 쓰기가 하나 늘어난다. 오래된 기록을 지우는 작업이 필요하다 |

- 어느 방법이든 마지막 방어선은 **DB의 유니크 제약**이다. 애플리케이션의 확인만으로는 동시에 들어온 같은 메시지를 막지 못한다.
- Kafka의 "정확히 한 번"(트랜잭션)은 Kafka 안에서 읽고 쓰는 경우에만 해당한다. 외부 DB에 저장하는 이 프로젝트에서는 저장을 멱등하게 만드는 것이 일반적인 방법이다.

## 강제 종료 뒤 컨슈머가 45초 동안 멈추는 이유

2026-12-18 · 관련: `docs/experiments/18-consumer-kill.md`, `docs/decisions/010-consumer-failure.md`

18에서 컨슈머를 `kill -9`로 죽이고 10초 뒤 다시 띄웠다. 프로세스는 5~7초 만에 떴지만, 파티션은 종료 약 45초 뒤에야 받았다.

- 컨슈머는 정상 종료할 때 그룹을 떠난다고 브로커에 알린다. 브로커는 바로 파티션을 다시 나눈다.
- 강제 종료된 컨슈머는 알리지 못한다. 브로커는 하트비트가 `session.timeout.ms`(기본 45초) 동안 오지 않아야 그 컨슈머를 그룹에서 뺀다.
- 그 사이 새 컨슈머가 들어와도, 파티션을 다시 나누는 작업이 죽은 컨슈머를 기다리느라 끝나지 않는다(추정, 18의 시각 기록과 맞음).

줄이는 방법 (측정 안 함):

| 방법 | 효과 | 대가 |
|---|---|---|
| `session.timeout.ms`를 낮춘다 (예: 10초, `heartbeat.interval.ms`는 그 1/3 이하) | 죽은 컨슈머를 더 빨리 뺀다 | GC나 네트워크 지연으로 잠깐 멈춘 컨슈머도 빠져, 불필요한 재분배가 늘 수 있다 |
| 고정 멤버십 `group.instance.id` | 같은 ID로 세션 시간 안에 다시 뜨면 재분배 없이 원래 파티션을 바로 받는다 | 인스턴스마다 고유한 ID를 정해야 한다. 다시 뜨지 않으면 세션 시간 동안 그 파티션은 아무도 처리하지 않는다 |
| 새 리밸런스 프로토콜 `group.protocol=consumer` (KIP-848, Kafka 4.x) | 재분배가 컨슈머 전체를 멈추지 않고 점진적으로 일어난다 | 죽은 컨슈머를 알아채는 데는 여전히 세션 시간(브로커 설정 `group.consumer.session.timeout.ms`, 기본 45초)이 걸린다 |

- 이 프로젝트처럼 컨슈머 하나를 같은 자리에서 다시 띄우는 구성에는 고정 멤버십이 가장 잘 맞는다.
- 20에서 측정했다. 고정 멤버십으로 강제 종료 뒤 저장 공백이 45.14초 → 14.68초가 되어 정상 종료(19)와 같은 수준이 됐다. 다시 받은 메시지(2회차 37건)는 그대로라 멱등 저장은 여전히 필요하다.

고정 멤버십의 단점 — "같은 ID로 금방 다시 뜬다"는 가정이 깨질 때 드러난다:

- **다시 뜨지 않으면 그동안 파티션이 멈춘다.** 고정 멤버는 정상 종료해도 그룹을 떠난다고 알리지 않는다(곧 돌아온다고 보고 자리를 비워 둠). 컨슈머 수를 줄이거나 다른 ID로 옮기면 세션 시간 동안 그 파티션을 아무도 처리하지 않는다.
- **ID를 직접 관리해야 한다.** 인스턴스마다 고유하고 재시작해도 바뀌지 않는 ID가 필요하다(Kubernetes면 보통 StatefulSet 파드 이름). 두 인스턴스가 같은 ID를 쓰면 나중에 뜬 쪽이 먼저 뜬 쪽을 밀어내고, 밀려난 쪽은 `FencedInstanceIdException`으로 멈춘다.
- **자동 확장과 맞지 않는다.** 인스턴스가 수시로 생기고 사라지면 고정 ID를 붙이기 어렵고, 붙여도 위의 대기가 매번 생긴다.
- **세션 시간과 맞물린다.** 재시작을 넉넉히 기다리려고 `session.timeout.ms`를 늘리면, 진짜로 죽어 안 돌아올 때 알아채는 시간도 늘어난다.
- **줄여 주는 것은 재시작 때의 재분배뿐이다.** 컨슈머를 늘리거나 줄일 때의 재분배와 중복 수신은 그대로다.

맞는 곳: 컨슈머 수가 고정되고 위치가 안정적인 구성. 맞지 않는 곳: 자동 확장처럼 인스턴스가 자주 바뀌는 구성. 이 프로젝트에서는 운영 설정으로 고정하지 않고 측정 스크립트의 옵션(`INSTANCE_ID`)으로만 둔다.

## 컨슈머 저장 속도를 더 높이는 방법 (이론, 측정 안 함)

2026-12-18 · 관련: `docs/experiments/16-kafka-batch.md`, `17-kafka-batch500-live.md`

16에서 배치 하나의 비용은 "고정 약 1.1ms + 건당 약 0.01ms"였다. 배치 2000에서는 건당 비용(INSERT 한 행)이 대부분이라, 배치를 더 키워도 초당 약 10만 건 근처에서 멈출 것으로 봤다. 그 위로 가려면 비용의 종류별로 다른 방법이 필요하다. 아래는 측정하지 않은 이론 정리다.

| 줄이려는 비용 | 방법 | 얻는 것 | 잃는 것 |
|---|---|---|---|
| 건당 INSERT | `COPY`로 넣기 | 대량 입력에서 `INSERT`보다 빠르다. 파싱·계획 비용이 적다 | `ON CONFLICT`를 못 쓴다. 임시 테이블에 `COPY` 후 `INSERT ... SELECT ... ON CONFLICT`로 옮기는 두 단계가 된다 |
| 커밋 대기(디스크 기록) | `synchronous_commit = off` (트랜잭션 단위로도 설정 가능) | 커밋이 디스크 기록을 기다리지 않는다 | DB가 죽으면 마지막 몇 ms의 커밋이 사라질 수 있다. 다만 Kafka 오프셋 커밋이 DB 커밋 뒤라면 메시지를 다시 받아 `ON CONFLICT`로 다시 저장되므로 복구된다 |
| 같은 행 잠금 | 재고 행 나누기 (공연당 N개 행) | 컨슈머 여러 개가 서로 다른 행을 잠가 동시에 쓸 수 있다 | 남은 재고는 N개 행의 합이다. 한 행이 0이면 다른 행에서 빼는 처리가 필요하다 |
| 같은 행 잠금 | DB 재고는 나중에 맞추기 (예매는 INSERT만) | 잠금이 아예 없다. 저장이 INSERT만 남는다 | DB의 조건부 차감(초과 판매의 두 번째 방어선)이 사라진다. Redis만 믿게 된다 |
| 컨슈머 1개의 한계 | 공연 ID로 파티션 키를 정하고 파티션·컨슈머를 늘리기 | 공연이 여러 개면 공연마다 다른 컨슈머가 맡아 잠금이 겹치지 않는다 | 한 공연에 몰리는 이 프로젝트의 시나리오(공연 1개)에서는 효과가 없다 |

- 이 프로젝트에서는 배치 500으로 저장 능력이 판매 속도의 10배 이상이라, 위 방법은 지금 필요하지 않다(17).
- 응답 시간(p95 약 6.6ms)의 대부분은 저장이 아니라 Kafka 전송 확인(`acks=all`)을 기다리는 시간으로 보인다(14 해석). 응답을 더 줄이려면 저장 쪽이 아니라 프로듀서 설정(`linger.ms`, `acks`)을 봐야 한다. `acks`를 낮추면 접수했다고 응답한 메시지를 잃을 수 있다(decisions/008).

## 비동기 DB 드라이버(R2DBC)는 DB 안의 잠금을 줄이지 않는다

2026-12-18 · 관련: `docs/experiments/12-redis-lua-stock100k.md`, `13-kafka-stock100k.md`

- R2DBC는 DB 응답을 기다리는 동안 애플리케이션 스레드를 붙잡지 않는 드라이버다. 개선되는 것은 **앱 쪽의 대기 방식**이다. 적은 스레드로 많은 요청을 동시에 처리할 수 있다.
- 병목이 **DB 안**에 있으면 효과가 없다. 12·13에서 추정한 병목은 모든 저장이 같은 공연 행을 UPDATE하고, Postgres가 그 행을 커밋까지 잠가 한 줄로 처리되는 것이다. 드라이버가 비동기여도 잠금은 그대로라 저장 속도(초당 약 1,000건)는 비슷했을 것이다(추정, 측정 안 함).
- 들어오는 양(초당 7,000건)이 처리량(초당 1,100건)보다 많으면 대기 줄은 계속 길어진다. 기다리는 방식을 비동기로 바꿔도 줄의 길이는 같다.
- R2DBC가 효과를 낼 만한 경우는 07·08처럼 커넥션·스레드 앞에서 줄을 서는 경우다. 이 프로젝트에서는 매진 경로를 Redis로 옮겨(09) 해결했다.
- 같은 행 잠금을 줄이는 방법:
  - 배치 저장: N건을 모아 재고를 한 번에 N만큼 줄인다. 잠금 횟수가 1/N이 된다.
  - 재고 행 나누기: 한 공연의 재고를 여러 행으로 쪼개 잠금을 분산한다.
  - DB 재고는 나중에 맞추기: Redis를 재고의 기준으로 두고, DB는 예매 INSERT만 한다.

## Kafka 라이브러리 층: `kafka-clients` → `spring-kafka` → Boot starter

2026-12-18 · 쓰인 곳: `build.gradle`, `reservation/strategy/KafkaReservationStrategy.java`, `ReservationSaver.java`

```
spring-boot-starter-kafka   ← Boot 4에서 새로 생김
└─ spring-boot-kafka        ← Kafka 자동 설정 (Boot 4에서 별도 모듈로 분리)
   └─ spring-kafka          ← Spring이 만든 Kafka 지원 라이브러리
      └─ kafka-clients      ← Apache Kafka 공식 클라이언트
```

- 전에 써 본 것은 맨 아래 `kafka-clients`다. `KafkaProducer`, `KafkaConsumer`를 직접 만들고, `poll()` 루프와 오프셋 커밋, 재시도를 직접 짠다.
- `spring-kafka`는 그 위에 Spring 방식으로 감싼 층이다.

| `kafka-clients`로 직접 | `spring-kafka` |
|---|---|
| `new KafkaProducer<>(props)` + `send()` | `KafkaTemplate.send()` (bean으로 주입) |
| `poll()` 루프, 스레드 관리 | `@KafkaListener` 메서드 하나 |
| `Properties`에 설정 | `application.yaml`의 `spring.kafka.*` |
| 실패 시 재시도·별도 토픽 저장을 직접 구현 | `DefaultErrorHandler` + `DeadLetterPublishingRecoverer`(DLT) |
| 직렬화 클래스 직접 지정 | `JacksonJsonSerializer` 등 제공 |

- Boot 3까지는 starter가 없었다. `spring-kafka`만 추가하면 Boot의 공용 자동 설정이 `KafkaTemplate` 등을 만들어 줬다.
- Boot 4는 자동 설정을 기술별 모듈로 쪼갰다. 그래서 `spring-boot-starter-kafka`를 쓴다. `spring-kafka`만 넣으면 자동 설정 모듈이 빠져 bean이 안 만들어질 가능성이 크다(구조로 판단, 직접 시험하진 않음).
- 버전은 Boot가 맞춰 준다. 이 프로젝트는 Boot 4.2.0 → `spring-kafka` 4.2.0 → `kafka-clients` 4.4.0이다.

## Redis에서 여러 단계를 원자적으로 처리하기: Lua 스크립트

2026-12-17 · 쓰인 곳: `src/main/resources/redis/reserve.lua`, `reservation/strategy/RedisLuaReservationStrategy.java`

- Redis의 기본은 명령 하나씩이다. 명령 하나(`DECR`, `SET NX` 등)는 원자적이라, 그것으로 충분하면 Lua가 필요 없다(08의 DECR 방식).
- "확인하고 결과에 따라 바꾼다"처럼 여러 단계를 묶어야 할 때 방법이 갈린다.

| 방법 | 특징 |
|---|---|
| Lua 스크립트 (`EVAL`) | 조건 분기가 가능하고, 실행 중에 다른 명령이 끼지 않는다. 재고 차감에서 가장 흔히 쓴다. |
| `MULTI`/`EXEC` 트랜잭션 | 명령을 묶어 실행하지만, 중간에 읽은 값으로 분기할 수 없다. `WATCH`와 함께 쓰면 충돌 시 재시도해야 한다. |
| Redis Functions (7.0+) | Lua 스크립트의 후속이다. 이름을 붙여 서버에 등록해 두고 호출한다. |
| 분산 락 (예: Redisson) | 락을 잡고 여러 명령을 실행한다. 단순하지만 락 대기가 생겨 느리다. |

- 선착순 재고처럼 "확인 후 차감"이 핵심이면 Lua가 사실상 표준적인 선택이다.
- 주의: Redis는 명령을 하나씩 처리하므로 스크립트가 도는 동안 다른 요청은 모두 기다린다. 스크립트는 짧게 유지한다.
- 주의: Redis Cluster에서는 한 스크립트가 다루는 키가 같은 슬롯에 있어야 한다. `{event:1}` 같은 해시 태그로 묶는다. 지금은 단일 Redis라 해당 없다.
- Spring에서는 `RedisScript.of(new ClassPathResource(...), Long.class)`로 읽고 `redisTemplate.execute(script, keys, args)`로 실행한다. 내부적으로 `EVALSHA`를 먼저 시도해 스크립트 본문을 매번 보내지 않는다.

## `@ConditionalOnProperty`로 구현체 하나만 등록하기

2026-12-17 · 쓰인 곳: `reservation/strategy/NoLockReservationStrategy.java`

```java
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "no-lock")
```

- 프로퍼티 값이 맞을 때만 bean을 등록한다. `@Profile`과 비슷하지만, 기준이 profile 이름이 아니라 임의의 프로퍼티 값이다.
- profile은 여러 개를 동시에 켤 수 있어 같은 인터페이스 구현체가 둘 등록될 수 있다. 프로퍼티는 키 하나에 값 하나라 하나만 맞는다.
- 값이 없거나 오타가 나면 등록되는 bean이 없어 앱 시작이 실패한다. 빈 값일 때도 등록하려면 `matchIfMissing = true`를 쓴다.
- 환경변수 `RESERVATION_STRATEGY`는 `reservation.strategy`로 자동 매핑된다(relaxed binding).
