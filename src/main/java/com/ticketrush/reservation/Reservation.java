package com.ticketrush.reservation;

import java.time.Instant;
import java.util.UUID;

import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;

@Entity
public class Reservation {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    private UUID requestId;

    private Long eventId;

    private Long userId;

    private Instant createdAt;

    protected Reservation() {
    }

    public Reservation(UUID requestId, Long eventId, Long userId) {
        this.requestId = requestId;
        this.eventId = eventId;
        this.userId = userId;
        this.createdAt = Instant.now();
    }

    public Long getId() {
        return id;
    }
}
