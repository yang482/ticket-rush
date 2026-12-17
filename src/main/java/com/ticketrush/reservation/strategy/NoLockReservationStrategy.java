package com.ticketrush.reservation.strategy;

import java.util.UUID;

import com.ticketrush.event.Event;
import com.ticketrush.common.NotFoundException;
import com.ticketrush.event.EventRepository;
import com.ticketrush.reservation.Reservation;
import com.ticketrush.reservation.ReservationRepository;
import com.ticketrush.reservation.ReservationStrategy;
import com.ticketrush.reservation.SoldOutException;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

/**
 * 1-1. 락 없이 재고 조회 -> 차감 -> 저장. 초과 판매를 재현하는 기준점이다.
 * <p>
 * 커밋 시점에 {@code UPDATE event SET remaining_quantity = ?}로 메모리에서 줄인 값을 그대로 쓴다.
 * 동시에 같은 재고를 읽은 요청들은 서로의 차감을 덮어쓰므로, 예매 건수가 재고를 넘을 수 있다.
 */
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "no-lock")
public class NoLockReservationStrategy implements ReservationStrategy {

    private final EventRepository eventRepository;
    private final ReservationRepository reservationRepository;

    public NoLockReservationStrategy(EventRepository eventRepository, ReservationRepository reservationRepository) {
        this.eventRepository = eventRepository;
        this.reservationRepository = reservationRepository;
    }

    @Override
    @Transactional
    public void reserve(UUID requestId, Long eventId, Long userId) {
        Event event = eventRepository.findById(eventId)
                .orElseThrow(() -> new NotFoundException("공연", eventId));

        if (event.getRemainingQuantity() < 1) {
            // 이미 성공한 요청이 매진 뒤에 재시도한 경우는 성공으로 본다 (decisions/003)
            if (reservationRepository.existsByRequestId(requestId)) {
                return;
            }
            throw new SoldOutException();
        }

        // 변경 감지로 커밋 시점에 UPDATE된다. save()를 따로 부르지 않는다.
        event.decreaseRemainingQuantity();
        reservationRepository.save(new Reservation(requestId, eventId, userId));
    }
}
