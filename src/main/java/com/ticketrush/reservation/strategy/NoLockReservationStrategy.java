package com.ticketrush.reservation.strategy;

import java.util.UUID;

import com.ticketrush.reservation.ReservationStrategy;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * 1-1. 락 없이 재고 조회 -> 차감 -> 저장. 초과 판매를 재현하는 기준점이다.
 */
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "no-lock")
public class NoLockReservationStrategy implements ReservationStrategy {

    @Override
    public void reserve(UUID requestId, Long eventId, Long userId) {
        // TODO 3단계에서 구현
        throw new UnsupportedOperationException("아직 구현하지 않았습니다");
    }
}
