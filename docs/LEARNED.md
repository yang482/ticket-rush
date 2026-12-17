# 새로 알게 된 것

작업하면서 처음 알게 된 것만 짧게 남긴다. 최신 항목을 위에 둔다.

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
