# 새로 알게 된 것: Redis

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
