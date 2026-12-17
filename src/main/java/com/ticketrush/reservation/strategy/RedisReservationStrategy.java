package com.ticketrush.reservation.strategy;

import java.util.UUID;

import com.ticketrush.common.NotFoundException;
import com.ticketrush.event.EventRepository;
import com.ticketrush.reservation.Reservation;
import com.ticketrush.reservation.ReservationRepository;
import com.ticketrush.reservation.ReservationStrategy;
import com.ticketrush.reservation.SoldOutException;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * 2단계. Redis에서 재고를 먼저 확보(선점)한 요청만 DB에 저장한다 (decisions/006).
 * <p>
 * 재고 확보는 DECR 한 번이다. 결과가 음수면 매진이므로 INCR로 되돌린다. Redis는 명령을 하나씩 처리하므로
 * DECR 결과가 0 이상인 요청은 재고 수만큼만 나온다. DB에서도 조건부 UPDATE로 한 번 더 지킨다.
 */
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "redis")
public class RedisReservationStrategy implements ReservationStrategy {

    private final StringRedisTemplate redis;
    private final TransactionTemplate transaction;
    private final EventRepository eventRepository;
    private final ReservationRepository reservationRepository;

    public RedisReservationStrategy(StringRedisTemplate redis, TransactionTemplate transaction,
                                    EventRepository eventRepository, ReservationRepository reservationRepository) {
        this.redis = redis;
        this.transaction = transaction;
        this.eventRepository = eventRepository;
        this.reservationRepository = reservationRepository;
    }

    public static String stockKey(Long eventId) {
        return "stock:event:" + eventId;
    }

    @Override
    public void reserve(UUID requestId, Long eventId, Long userId) {
        String key = stockKey(eventId);
        Long left = redis.opsForValue().decrement(key);
        if (left == null || left < 0) {
            redis.opsForValue().increment(key);
            rejectSoldOut(requestId, eventId);
            return;
        }

        try {
            transaction.executeWithoutResult(status -> {
                if (eventRepository.decreaseRemainingQuantityIfAvailable(eventId) == 0) {
                    // Redis는 재고가 있다고 했는데 DB에는 없다. 두 재고가 어긋났다는 뜻이므로 오류로 드러낸다
                    throw new IllegalStateException("Redis와 DB 재고가 다릅니다: eventId=" + eventId);
                }
                reservationRepository.save(new Reservation(requestId, eventId, userId));
            });
        } catch (RuntimeException e) {
            // DB 저장이 실패하면(중복 requestId 포함) 확보한 재고를 Redis에 돌려준다. 서버가 죽으면 돌려주지 못한다
            redis.opsForValue().increment(key);
            throw e;
        }
    }

    /** 매진 경로. 003대로 이미 성공한 요청의 재시도인지 DB에서 확인한다 (decisions/006). */
    private void rejectSoldOut(UUID requestId, Long eventId) {
        if (reservationRepository.existsByRequestId(requestId)) {
            return;
        }
        if (!eventRepository.existsById(eventId)) {
            throw new NotFoundException("공연", eventId);
        }
        throw new SoldOutException();
    }
}
