package com.ticketrush.reservation;

import java.util.UUID;

import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/reservations")
public class ReservationController {

    private final ReservationStrategy reservationStrategy;

    public ReservationController(ReservationStrategy reservationStrategy) {
        this.reservationStrategy = reservationStrategy;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public ReservationResponse reserve(@RequestBody ReservationRequest request) {
        if (request.requestId() == null || request.eventId() == null || request.userId() == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "requestId, eventId, userId는 필수입니다");
        }
        try {
            reservationStrategy.reserve(request.requestId(), request.eventId(), request.userId());
        } catch (DataIntegrityViolationException e) {
            // 이미 성공한 요청의 재시도다. 처음과 같은 응답을 준다 (decisions/003)
            if (!DuplicateRequest.isCause(e)) {
                throw e;
            }
        }
        return new ReservationResponse(request.requestId());
    }

    public record ReservationRequest(UUID requestId, Long eventId, Long userId) {
    }

    public record ReservationResponse(UUID requestId) {
    }
}
