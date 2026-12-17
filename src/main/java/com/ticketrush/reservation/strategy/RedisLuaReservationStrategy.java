package com.ticketrush.reservation.strategy;

import java.util.List;
import java.util.UUID;

import static com.ticketrush.reservation.strategy.RedisStockScripts.ALREADY_RESERVED;
import static com.ticketrush.reservation.strategy.RedisStockScripts.NO_EVENT;
import static com.ticketrush.reservation.strategy.RedisStockScripts.RELEASE;
import static com.ticketrush.reservation.strategy.RedisStockScripts.RESERVE;
import static com.ticketrush.reservation.strategy.RedisStockScripts.RESERVED;
import static com.ticketrush.reservation.strategy.RedisStockScripts.SOLD_OUT;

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
 * 2단계 개선. 중복 확인, 공연 확인, 재고 차감을 Lua 스크립트 하나로 Redis 안에서 끝낸다 (decisions/007).
 * <p>
 * 매진 요청은 DB에 가지 않는다. 재고를 확보한 요청만 DB에 저장하고, DB에서도 조건부 UPDATE로 한 번 더 지킨다.
 */
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "redis-lua")
public class RedisLuaReservationStrategy implements ReservationStrategy {

    private final StringRedisTemplate redis;
    private final TransactionTemplate transaction;
    private final EventRepository eventRepository;
    private final ReservationRepository reservationRepository;

    public RedisLuaReservationStrategy(StringRedisTemplate redis, TransactionTemplate transaction,
                                       EventRepository eventRepository, ReservationRepository reservationRepository) {
        this.redis = redis;
        this.transaction = transaction;
        this.eventRepository = eventRepository;
        this.reservationRepository = reservationRepository;
    }

    public static String reservedKey(Long eventId) {
        return "reserved:event:" + eventId;
    }

    @Override
    public void reserve(UUID requestId, Long eventId, Long userId) {
        List<String> keys = RedisStockScripts.keys(eventId);
        String id = requestId.toString();

        Long result = redis.execute(RESERVE, keys, id);
        if (result == null) {
            throw new IllegalStateException("Redis 스크립트 결과가 없습니다");
        }
        if (result == ALREADY_RESERVED) {
            return; // 이미 재고를 확보한 요청의 재시도 (003: 201)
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
            transaction.executeWithoutResult(status -> {
                if (eventRepository.decreaseRemainingQuantityIfAvailable(eventId) == 0) {
                    // Redis는 재고가 있다고 했는데 DB에는 없다. 두 재고가 어긋났다는 뜻이므로 오류로 드러낸다
                    throw new IllegalStateException("Redis와 DB 재고가 다릅니다: eventId=" + eventId);
                }
                reservationRepository.save(new Reservation(requestId, eventId, userId));
            });
        } catch (RuntimeException e) {
            // DB 저장이 실패하면 재고와 requestId 표시를 함께 돌려준다. 서버가 죽으면 돌려주지 못한다
            redis.execute(RELEASE, keys, id);
            throw e;
        }
    }
}
