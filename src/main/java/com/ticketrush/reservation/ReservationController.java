package com.ticketrush.reservation;

import java.util.UUID;

import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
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
    public ResponseEntity<ReservationResponse> reserve(@RequestBody ReservationRequest request) {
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
        // 저장 전에 응답하는 방식은 "접수됨"(202)으로 응답한다 (decisions/008)
        HttpStatus status = reservationStrategy.savesAfterResponse() ? HttpStatus.ACCEPTED : HttpStatus.CREATED;
        return ResponseEntity.status(status).body(new ReservationResponse(request.requestId()));
    }

    public record ReservationRequest(UUID requestId, Long eventId, Long userId) {
    }

    public record ReservationResponse(UUID requestId) {
    }
}
