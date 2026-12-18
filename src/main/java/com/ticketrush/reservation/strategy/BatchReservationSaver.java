package com.ticketrush.reservation.strategy;

import java.sql.PreparedStatement;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.stream.Collectors;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnExpression;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * kafka 방식의 배치 컨슈머. 메시지를 모아 한 트랜잭션에서 저장한다 (decisions/009).
 * <p>
 * 공연마다 INSERT 한 번, 재고 UPDATE 한 번이다. 같은 공연 행을 잠그는 횟수가 배치 크기만큼 줄어든다.
 * 이미 저장된 requestId(메시지 재전달)는 ON CONFLICT로 건너뛰고, 실제로 저장된 수만큼만 재고를 줄인다.
 */
@Component
@ConditionalOnExpression("'${reservation.strategy}' == 'kafka' and ${reservation.kafka.batch-size} > 1")
public class BatchReservationSaver {

    private static final Logger log = LoggerFactory.getLogger(BatchReservationSaver.class);

    private static final String INSERT = """
            INSERT INTO reservation (request_id, event_id, user_id, created_at)
            SELECT t.request_id, ?, t.user_id, now()
            FROM unnest(?::uuid[], ?::bigint[]) AS t(request_id, user_id)
            ON CONFLICT (request_id) DO NOTHING
            """;

    private static final String DECREASE = """
            UPDATE event SET remaining_quantity = remaining_quantity - ?
            WHERE id = ? AND remaining_quantity >= ?
            """;

    private final TransactionTemplate transaction;
    private final JdbcTemplate jdbc;

    public BatchReservationSaver(TransactionTemplate transaction, JdbcTemplate jdbc) {
        this.transaction = transaction;
        this.jdbc = jdbc;
    }

    /** max.poll.records를 배치 크기로 두어 한 번에 최대 그만큼 받는다 */
    @KafkaListener(topics = KafkaReservationStrategy.TOPIC, groupId = "reservation-saver", batch = "true",
            concurrency = "${reservation.kafka.consumers}",
            properties = "max.poll.records=${reservation.kafka.batch-size}")
    public void save(List<ReservationMessage> messages) {
        Map<Long, List<ReservationMessage>> byEvent =
                messages.stream().collect(Collectors.groupingBy(ReservationMessage::eventId));
        // 실패하면 배치 전체가 롤백되고, 오류 처리 설정대로 재시도한 뒤 DLT로 옮긴다
        transaction.executeWithoutResult(status -> byEvent.forEach(this::saveEvent));
    }

    private void saveEvent(Long eventId, List<ReservationMessage> messages) {
        int inserted = insertIgnoringDuplicates(eventId, messages);
        if (inserted < messages.size()) {
            // 이미 저장된 메시지를 다시 받았다(컨슈머가 오프셋 커밋 전에 멈춘 경우 등). 장애 실험에서 센다 (decisions/010)
            log.info("중복 메시지 건너뜀: {}건 (배치 {}건)", messages.size() - inserted, messages.size());
        }
        if (inserted == 0) {
            return; // 모두 이미 저장된 메시지다
        }
        // 공연 행 잠금은 INSERT 뒤에 잡아, 잠금을 쥐고 있는 시간을 줄인다
        if (jdbc.update(DECREASE, inserted, eventId, inserted) == 0) {
            // Redis는 재고가 있다고 했는데 DB에는 없다. 두 재고가 어긋났다는 뜻이므로 오류로 드러낸다
            throw new IllegalStateException("Redis와 DB 재고가 다릅니다: eventId=" + eventId + ", 저장 " + inserted);
        }
    }

    private int insertIgnoringDuplicates(Long eventId, List<ReservationMessage> messages) {
        UUID[] requestIds = messages.stream().map(ReservationMessage::requestId).toArray(UUID[]::new);
        Long[] userIds = messages.stream().map(ReservationMessage::userId).toArray(Long[]::new);
        return jdbc.update(con -> {
            PreparedStatement ps = con.prepareStatement(INSERT);
            ps.setLong(1, eventId);
            ps.setArray(2, con.createArrayOf("uuid", requestIds));
            ps.setArray(3, con.createArrayOf("bigint", userIds));
            return ps;
        });
    }
}
