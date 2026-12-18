package com.ticketrush.reservation;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.UUID;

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
 * Redis에서 재고를 확보한 뒤 Kafka에 발행하기 전에 서버가 죽은 경우를 재현한다 (decisions/011).
 * <p>
 * 죽은 순간의 상태(Redis 재고는 줄고 requestId는 집합에 있지만, 메시지는 없음)를 직접 만든 뒤
 * 클라이언트가 같은 requestId로 재시도하면 예매가 저장되는지 확인한다.
 */
@Testcontainers
@SpringBootTest(properties = "reservation.strategy=kafka")
class KafkaRetryAfterCrashTest {

    private static final int STOCK = 10;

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
    void 발행_전에_죽은_요청을_재시도하면_예매가_저장된다() throws InterruptedException {
        UUID requestId = UUID.randomUUID();
        // reserve.lua까지만 실행되고 Kafka 발행 전에 서버가 죽은 상태
        redis.opsForValue().decrement(RedisReservationStrategy.stockKey(1L));
        redis.opsForSet().add(RedisLuaReservationStrategy.reservedKey(1L), requestId.toString());

        reservationStrategy.reserve(requestId, 1L, 1L); // 응답을 못 받은 클라이언트의 재시도

        assertThat(waitSaved(requestId, 1)).as("저장된 예매 수").isEqualTo(1);
        assertThat(remaining()).as("남은 재고").isEqualTo(STOCK - 1);
    }

    @Test
    void 이미_저장된_요청을_재시도해도_한_번만_저장된다() throws InterruptedException {
        UUID requestId = UUID.randomUUID();
        reservationStrategy.reserve(requestId, 1L, 1L);
        assertThat(waitSaved(requestId, 1)).isEqualTo(1);

        reservationStrategy.reserve(requestId, 1L, 1L); // 재시도로 같은 메시지가 한 번 더 발행된다
        Thread.sleep(3_000); // 다시 보낸 메시지를 컨슈머가 처리할 시간

        assertThat(waitSaved(requestId, 1)).as("저장된 예매 수").isEqualTo(1);
        assertThat(remaining()).as("남은 재고").isEqualTo(STOCK - 1);
    }

    /** requestId의 예매가 expected건 저장될 때까지 최대 30초 기다리고, 저장된 수를 돌려준다. */
    private int waitSaved(UUID requestId, int expected) throws InterruptedException {
        long deadline = System.currentTimeMillis() + 30_000;
        int saved;
        do {
            saved = jdbcTemplate.queryForObject(
                    "SELECT COUNT(*) FROM reservation WHERE request_id = ?", Integer.class, requestId);
            if (saved >= expected) {
                break;
            }
            Thread.sleep(200);
        } while (System.currentTimeMillis() < deadline);
        return saved;
    }

    private int remaining() {
        return jdbcTemplate.queryForObject("SELECT remaining_quantity FROM event WHERE id = 1", Integer.class);
    }
}
