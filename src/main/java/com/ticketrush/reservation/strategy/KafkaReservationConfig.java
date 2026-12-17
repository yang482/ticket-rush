package com.ticketrush.reservation.strategy;

import org.apache.kafka.clients.admin.NewTopic;
import org.apache.kafka.common.TopicPartition;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.kafka.config.TopicBuilder;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.listener.CommonErrorHandler;
import org.springframework.kafka.listener.DeadLetterPublishingRecoverer;
import org.springframework.kafka.listener.DefaultErrorHandler;
import org.springframework.util.backoff.FixedBackOff;

/**
 * kafka 방식의 토픽과 컨슈머 실패 처리 (decisions/008).
 */
@Configuration
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "kafka")
class KafkaReservationConfig {

    static final String DLT = KafkaReservationStrategy.TOPIC + "-dlt";

    /** 파티션 수는 reservation.kafka.partitions로 바꾼다 (decisions/009) */
    @Bean
    NewTopic reservationsTopic(@Value("${reservation.kafka.partitions}") int partitions) {
        return TopicBuilder.name(KafkaReservationStrategy.TOPIC).partitions(partitions).replicas(1).build();
    }

    @Bean
    NewTopic reservationsDeadLetterTopic() {
        return TopicBuilder.name(DLT).partitions(1).replicas(1).build();
    }

    /** 1초 간격으로 3번 재시도하고, 그래도 실패하면 DLT로 옮긴 뒤 다음 메시지를 처리한다 */
    @Bean
    CommonErrorHandler reservationErrorHandler(KafkaTemplate<Object, Object> template) {
        var recoverer = new DeadLetterPublishingRecoverer(template, (record, e) -> new TopicPartition(DLT, -1));
        return new DefaultErrorHandler(recoverer, new FixedBackOff(1000L, 3));
    }
}
