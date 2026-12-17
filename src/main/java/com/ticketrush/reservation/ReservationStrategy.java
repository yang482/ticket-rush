package com.ticketrush.reservation;

import java.util.UUID;

/**
 * 예매 방식. 구현체는 {@code reservation.strategy} 값으로 하나만 등록된다 (decisions/001).
 */
public interface ReservationStrategy {

    /**
     * @param requestId 클라이언트가 요청마다 만드는 ID. 같은 값은 같은 예매로 처리한다.
     * @throws SoldOutException 남은 재고가 없을 때
     */
    void reserve(UUID requestId, Long eventId, Long userId);

    /**
     * DB 저장을 응답 뒤로 미루는 방식이면 true. 성공 응답이 201 대신 202가 된다 (decisions/008).
     */
    default boolean savesAfterResponse() {
        return false;
    }
}
