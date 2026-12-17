package com.ticketrush.reservation;

import java.util.UUID;

import org.springframework.data.jpa.repository.JpaRepository;

public interface ReservationRepository extends JpaRepository<Reservation, Long> {

    boolean existsByRequestId(UUID requestId);
}
