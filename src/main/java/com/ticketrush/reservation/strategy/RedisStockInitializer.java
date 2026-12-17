package com.ticketrush.reservation.strategy;

import com.ticketrush.event.EventRepository;

import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.boot.autoconfigure.condition.ConditionalOnExpression;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Component;

/**
 * 서버 시작 시 Redis에 재고가 없으면 DB의 남은 재고로 채운다. 이미 있으면 건드리지 않는다.
 * 측정 때는 run.sh가 매 회차 DB와 Redis 재고를 함께 초기화한다.
 * redis-lua 방식은 재고 키가 없으면 공연이 없다고 보므로(404), 모든 공연을 채워야 한다.
 */
@Component
@ConditionalOnExpression("'${reservation.strategy}' == 'redis' or '${reservation.strategy}' == 'redis-lua'")
public class RedisStockInitializer implements ApplicationRunner {

    private final StringRedisTemplate redis;
    private final EventRepository eventRepository;

    public RedisStockInitializer(StringRedisTemplate redis, EventRepository eventRepository) {
        this.redis = redis;
        this.eventRepository = eventRepository;
    }

    @Override
    public void run(ApplicationArguments args) {
        eventRepository.findAll().forEach(event -> redis.opsForValue()
                .setIfAbsent(RedisReservationStrategy.stockKey(event.getId()),
                        String.valueOf(event.getRemainingQuantity())));
    }
}
