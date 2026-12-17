package com.ticketrush.reservation;

import com.ticketrush.event.EventRepository;

import org.springframework.stereotype.Service;

@Service
public class ReservationService {

    private final EventRepository eventRepository;
    private final ReservationRepository reservationRepository;

    public ReservationService(EventRepository eventRepository, ReservationRepository reservationRepository) {
        this.eventRepository = eventRepository;
        this.reservationRepository = reservationRepository;
    }

    /**
     * @return 생성된 예매 ID
     * @throws SoldOutException 남은 재고가 없을 때
     */
    public Long reserve(Long eventId, Long userId) {
        // TODO 1-1: 락 없이 재고 조회 -> 차감 -> 저장
        // TODO 1-2: 비관적 락
        // TODO 1-3: 조건부 UPDATE
        throw new UnsupportedOperationException("아직 구현하지 않았습니다");
    }
}
