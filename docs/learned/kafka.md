# 새로 알게 된 것: Kafka

## 강제 종료 뒤 컨슈머가 45초 동안 멈추는 이유

2026-12-18 · 관련: `docs/experiments/redis-kafka/18-consumer-kill.md`, `docs/decisions/010-consumer-failure.md`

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
