package com.ticketrush.reservation.strategy;

import com.ticketrush.event.EventRepository;
import com.ticketrush.reservation.DuplicateRequest;
import com.ticketrush.reservation.Reservation;
import com.ticketrush.reservation.ReservationRepository;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnExpression;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * kafka 방식의 컨슈머. 메시지마다 DB 재고를 조건부로 차감하고 예매를 저장한다 (decisions/008).
 * 배치 크기가 1일 때 쓴다. 2 이상이면 {@link BatchReservationSaver}를 쓴다 (decisions/009).
 * <p>
 * 실패하면 {@link KafkaReservationConfig}의 설정대로 재시도한 뒤 DLT로 옮긴다.
 */
@Component
@ConditionalOnExpression("'${reservation.strategy}' == 'kafka' and ${reservation.kafka.batch-size} == 1")
public class ReservationSaver {

    private static final Logger log = LoggerFactory.getLogger(ReservationSaver.class);

    private final TransactionTemplate transaction;
    private final EventRepository eventRepository;
    private final ReservationRepository reservationRepository;

    public ReservationSaver(TransactionTemplate transaction, EventRepository eventRepository,
                            ReservationRepository reservationRepository) {
        this.transaction = transaction;
        this.eventRepository = eventRepository;
        this.reservationRepository = reservationRepository;
    }

    @KafkaListener(topics = KafkaReservationStrategy.TOPIC, groupId = "reservation-saver",
            concurrency = "${reservation.kafka.consumers}")
    public void save(ReservationMessage message) {
        try {
            transaction.executeWithoutResult(status -> {
                if (eventRepository.decreaseRemainingQuantityIfAvailable(message.eventId()) == 0) {
                    // Redis는 재고가 있다고 했는데 DB에는 없다. 두 재고가 어긋났다는 뜻이므로 오류로 드러낸다
                    throw new IllegalStateException("Redis와 DB 재고가 다릅니다: eventId=" + message.eventId());
                }
                reservationRepository.save(new Reservation(message.requestId(), message.eventId(), message.userId()));
            });
        } catch (DataIntegrityViolationException e) {
            // 같은 메시지를 다시 받았다(저장 후 오프셋 커밋 전에 컨슈머가 멈춘 경우 등). 이미 저장됐으니 넘어간다
            if (!DuplicateRequest.isCause(e)) {
                throw e;
            }
            log.info("중복 메시지 건너뜀: 1건 (requestId={})", message.requestId());
        }
    }
}
