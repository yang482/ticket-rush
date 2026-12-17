package com.ticketrush.reservation.strategy;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.kafka.config.KafkaListenerEndpointRegistry;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * 측정용. 컨슈머를 멈추고 다시 켠다 (decisions/009).
 * <p>
 * 판매 중에는 멈춰 메시지를 쌓아 두고, 판매가 끝난 뒤 켜서 쌓인 메시지를 처리하는 속도로 컨슈머의 저장 능력을 잰다.
 * 컨슈머가 판매 속도를 따라잡으면 저장 능력을 잴 수 없기 때문이다. run.sh의 BACKLOG=1에서 쓴다.
 */
@RestController
@RequestMapping("/internal/consumers")
@ConditionalOnProperty(name = "reservation.strategy", havingValue = "kafka")
public class ConsumerControlController {

    private final KafkaListenerEndpointRegistry registry;

    public ConsumerControlController(KafkaListenerEndpointRegistry registry) {
        this.registry = registry;
    }

    /** 처리 중인 메시지(배치)를 마친 뒤 멈춘다. 오프셋은 커밋되어, 다시 켜면 이어서 처리한다 */
    @PostMapping("/stop")
    public void stop() {
        registry.stop();
    }

    @PostMapping("/start")
    public void start() {
        registry.start();
    }
}
