package com.ticketrush.event;

import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;

@Entity
public class Event {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    private String name;

    private int totalQuantity;

    private int remainingQuantity;

    protected Event() {
    }

    public Long getId() {
        return id;
    }

    public int getRemainingQuantity() {
        return remainingQuantity;
    }

    /**
     * 재고를 1 줄인다. 매진 여부는 호출하는 쪽에서 먼저 확인한다.
     * 락 없이 호출하면 동시에 같은 재고를 읽은 요청들이 각자 줄인 값을 덮어쓴다 (갱신 유실).
     */
    public void decreaseRemainingQuantity() {
        if (remainingQuantity < 1) {
            throw new IllegalStateException("남은 재고가 없습니다: eventId=" + id);
        }
        remainingQuantity--;
    }
}
