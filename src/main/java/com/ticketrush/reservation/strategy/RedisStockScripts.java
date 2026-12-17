package com.ticketrush.reservation.strategy;

import java.util.List;

import org.springframework.core.io.ClassPathResource;
import org.springframework.data.redis.core.script.RedisScript;

/**
 * 재고 확보·반환 Lua 스크립트와 키 (decisions/007). redis-lua와 kafka 방식이 함께 쓴다.
 */
final class RedisStockScripts {

    static final RedisScript<Long> RESERVE =
            RedisScript.of(new ClassPathResource("redis/reserve.lua"), Long.class);
    static final RedisScript<Long> RELEASE =
            RedisScript.of(new ClassPathResource("redis/release.lua"), Long.class);

    // reserve.lua의 반환값
    static final long RESERVED = 1;
    static final long SOLD_OUT = 0;
    static final long ALREADY_RESERVED = 2;
    static final long NO_EVENT = -1;

    private RedisStockScripts() {
    }

    /** 스크립트에 넘기는 키: 재고 키, 재고를 확보한 requestId 집합 */
    static List<String> keys(Long eventId) {
        return List.of(RedisReservationStrategy.stockKey(eventId), RedisLuaReservationStrategy.reservedKey(eventId));
    }
}
