package com.ticketrush.reservation.strategy;

import java.util.List;
import java.util.UUID;
import java.util.concurrent.CompletionException;

import static com.ticketrush.reservation.strategy.RedisStockScripts.ALREADY_RESERVED;
import static com.ticketrush.reservation.strategy.RedisStockScripts.NO_EVENT;
import static com.ticketrush.reservation.strategy.RedisStockScripts.RELEASE;
import static com.ticketrush.reservation.strategy.RedisStockScripts.RESERVE;
import static com.ticketrush.reservation.strategy.RedisStockScripts.RESERVED;
import static com.ticketrush.reservation.strategy.RedisStockScripts.SOLD_OUT;

import com.ticketrush.common.NotFoundException;
import com.ticketrush.reservation.ReservationStrategy;
import com.ticketrush.reservation.SoldOutException;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Component;

/**
 * 3단계. 재고 확보는 redis-lua와 같고, DB 저장은 Kafka로 넘겨 응답 뒤에 한다 (decisions/008).
 * <p>
 * 브로커가 메시지를 저장했다고 확인한 뒤 202로 응답한다. 저장은 {@link ReservationSaver}가 한다.
 */
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "kafka")
public class KafkaReservationStrategy implements ReservationStrategy {

    public static final String TOPIC = "reservations";

    private final StringRedisTemplate redis;
    private final KafkaTemplate<String, ReservationMessage> kafka;

    public KafkaReservationStrategy(StringRedisTemplate redis, KafkaTemplate<String, ReservationMessage> kafka) {
        this.redis = redis;
        this.kafka = kafka;
    }

    @Override
    public void reserve(UUID requestId, Long eventId, Long userId) {
        List<String> keys = RedisStockScripts.keys(eventId);
        String id = requestId.toString();

        Long result = redis.execute(RESERVE, keys, id);
        if (result == null) {
            throw new IllegalStateException("Redis 스크립트 결과가 없습니다");
        }
        ReservationMessage message = new ReservationMessage(requestId, eventId, userId);
        if (result == ALREADY_RESERVED) {
            // 이미 재고를 확보한 요청의 재시도. 처음 요청이 발행 전에 죽었을 수 있으므로 다시 발행한다 (decisions/011).
            // 이미 발행·저장됐다면 컨슈머가 중복으로 건너뛴다. 실패해도 재고는 돌려주지 않는다(처음 요청이 저장됐을 수 있다)
            publish(id, message);
            return;
        }
        if (result == SOLD_OUT) {
            throw new SoldOutException();
        }
        if (result == NO_EVENT) {
            throw new NotFoundException("공연", eventId);
        }
        if (result != RESERVED) {
            throw new IllegalStateException("알 수 없는 Redis 스크립트 결과: " + result);
        }

        try {
            publish(id, message);
        } catch (IllegalStateException e) {
            // 전송하지 못했으면 확보한 재고를 돌려준다
            redis.execute(RELEASE, keys, id);
            throw e;
        }
    }

    /** 브로커 확인(acks=all)까지 기다린다. 실패는 delivery.timeout.ms 안에 예외로 돌아온다. */
    private void publish(String id, ReservationMessage message) {
        try {
            kafka.send(KafkaReservationStrategy.TOPIC, id, message).join();
        } catch (CompletionException e) {
            throw new IllegalStateException("Kafka 전송에 실패했습니다: requestId=" + id, e.getCause());
        }
    }

    @Override
    public boolean savesAfterResponse() {
        return true;
    }
}
