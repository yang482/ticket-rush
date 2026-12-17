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

    // TODO 재고 차감
}
