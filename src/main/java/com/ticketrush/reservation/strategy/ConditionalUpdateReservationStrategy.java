package com.ticketrush.reservation.strategy;

import java.util.UUID;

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
 * 1-3. 조건부 UPDATE. {@code remaining_quantity > 0}일 때만 1을 빼는 쿼리 하나로 재고를 차감한다.
 * <p>
 * 같은 행을 바꾸려는 요청들은 DB 행 락에서 차례로 처리되고, 각자 최신 재고를 다시 확인한다.
 * 그래서 재고보다 많이 팔리지 않는다. 대신 같은 행에 요청이 몰리면 행 락 대기가 생긴다.
 */
@Component
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "conditional-update")
public class ConditionalUpdateReservationStrategy implements ReservationStrategy {

    private final EventRepository eventRepository;
    private final ReservationRepository reservationRepository;

    public ConditionalUpdateReservationStrategy(EventRepository eventRepository,
                                                ReservationRepository reservationRepository) {
        this.eventRepository = eventRepository;
        this.reservationRepository = reservationRepository;
    }

    @Override
    @Transactional
    public void reserve(UUID requestId, Long eventId, Long userId) {
        if (eventRepository.decreaseRemainingQuantityIfAvailable(eventId) == 0) {
            // 이미 성공한 요청이 매진 뒤에 재시도한 경우는 성공으로 본다 (decisions/003)
            if (reservationRepository.existsByRequestId(requestId)) {
                return;
            }
            if (!eventRepository.existsById(eventId)) {
                throw new NotFoundException("공연", eventId);
            }
            throw new SoldOutException();
        }

        // 같은 requestId면 유니크 제약 위반으로 트랜잭션 전체가 롤백되어 재고 차감도 되돌려진다 (decisions/003)
        reservationRepository.save(new Reservation(requestId, eventId, userId));
    }
}
