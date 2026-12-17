package com.ticketrush.reservation.strategy;

import java.util.UUID;

/** kafka 방식에서 재고를 확보한 예매를 DB 저장 쪽으로 넘기는 메시지 (decisions/008). */
public record ReservationMessage(UUID requestId, Long eventId, Long userId) {
}
