package com.ticketrush.reservation;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.testcontainers.containers.GenericContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;
import org.testcontainers.kafka.KafkaContainer;
import org.testcontainers.postgresql.PostgreSQLContainer;
import org.testcontainers.utility.MountableFile;

import com.ticketrush.reservation.strategy.RedisLuaReservationStrategy;
import com.ticketrush.reservation.strategy.RedisReservationStrategy;

/**
 * 재고보다 많은 요청이 동시에 와도 재고만큼만 예매되는지 확인한다 (decisions/005).
 * <p>
 * 기본은 조건부 UPDATE를 검사한다. 다른 방식은 {@code TEST_STRATEGY=redis ./gradlew test --rerun}처럼 바꿔 돌린다.
 * kafka 방식의 컨슈머 수와 배치 크기는 {@code TEST_KAFKA_CONSUMERS}, {@code TEST_KAFKA_BATCH_SIZE}로 바꾼다.
 * 락 없는 방식은 이 테스트에 실패하는 것이 정상이다.
 */
@Testcontainers
@SpringBootTest(properties = {
        "reservation.strategy=${TEST_STRATEGY:conditional-update}",
        "reservation.kafka.consumers=${TEST_KAFKA_CONSUMERS:1}",
        "reservation.kafka.partitions=${TEST_KAFKA_CONSUMERS:1}",
        "reservation.kafka.batch-size=${TEST_KAFKA_BATCH_SIZE:1}"})
class ReservationConcurrencyTest {

    private static final int STOCK = 10;
    private static final int REQUESTS = 100;

    @Container
    static PostgreSQLContainer postgres = new PostgreSQLContainer("postgres:18")
            .withCopyFileToContainer(MountableFile.forHostPath("db/init/01-schema.sql"),
                    "/docker-entrypoint-initdb.d/01-schema.sql");

    @Container
    static GenericContainer<?> redisContainer = new GenericContainer<>("redis:8").withExposedPorts(6379);

    @Container
    static KafkaContainer kafkaContainer = new KafkaContainer("apache/kafka:4.4.0");

    @DynamicPropertySource
    static void datasource(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", postgres::getJdbcUrl);
        registry.add("spring.datasource.username", postgres::getUsername);
        registry.add("spring.datasource.password", postgres::getPassword);
        registry.add("spring.data.redis.host", redisContainer::getHost);
        registry.add("spring.data.redis.port", () -> redisContainer.getMappedPort(6379));
        registry.add("spring.kafka.bootstrap-servers", kafkaContainer::getBootstrapServers);
    }

    @Autowired
    ReservationStrategy reservationStrategy;

    @Autowired
    JdbcTemplate jdbcTemplate;

    @Autowired
    StringRedisTemplate redis;

    @BeforeEach
    void resetStock() {
        jdbcTemplate.execute("TRUNCATE TABLE reservation RESTART IDENTITY");
        jdbcTemplate.update("UPDATE event SET total_quantity = ?, remaining_quantity = ? WHERE id = 1", STOCK, STOCK);
        redis.opsForValue().set(RedisReservationStrategy.stockKey(1L), String.valueOf(STOCK));
        redis.delete(RedisLuaReservationStrategy.reservedKey(1L));
    }

    @Test
    void 재고보다_많은_동시_요청에도_재고만큼만_예매된다() throws InterruptedException {
        AtomicInteger succeeded = new AtomicInteger();
        AtomicInteger soldOut = new AtomicInteger();
        CountDownLatch start = new CountDownLatch(1);

        try (ExecutorService executor = Executors.newFixedThreadPool(REQUESTS)) {
            for (int i = 0; i < REQUESTS; i++) {
                long userId = i + 1;
                executor.submit(() -> {
                    start.await(); // 모든 스레드가 준비된 뒤 한꺼번에 시작한다
                    try {
                        reservationStrategy.reserve(UUID.randomUUID(), 1L, userId);
                        succeeded.incrementAndGet();
                    } catch (SoldOutException e) {
                        soldOut.incrementAndGet();
                    }
                    return null;
                });
            }
            start.countDown();
            executor.shutdown();
            assertThat(executor.awaitTermination(30, TimeUnit.SECONDS)).isTrue();
        }

        // kafka 방식은 응답 뒤에 컨슈머가 저장하므로 저장이 끝날 때까지 기다린다 (decisions/008)
        Integer reserved = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM reservation", Integer.class);
        long deadline = System.currentTimeMillis() + 30_000;
        while (reserved < succeeded.get() && System.currentTimeMillis() < deadline) {
            Thread.sleep(200);
            reserved = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM reservation", Integer.class);
        }
        Integer remaining = jdbcTemplate.queryForObject("SELECT remaining_quantity FROM event WHERE id = 1", Integer.class);

        assertThat(succeeded.get()).as("성공 응답 수").isEqualTo(STOCK);
        assertThat(soldOut.get()).as("매진 응답 수").isEqualTo(REQUESTS - STOCK);
        assertThat(reserved).as("저장된 예매 수").isEqualTo(STOCK);
        assertThat(remaining).as("남은 재고").isZero();
    }
}
