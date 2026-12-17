package com.ticketrush.reservation;

import org.hibernate.exception.ConstraintViolationException;
import org.springframework.dao.DataIntegrityViolationException;

/**
 * 같은 requestId로 다시 저장하려다 유니크 제약에 걸렸는지 판단한다 (decisions/003).
 */
public final class DuplicateRequest {

    private static final String CONSTRAINT = "uk_reservation_request";

    private DuplicateRequest() {
    }

    public static boolean isCause(DataIntegrityViolationException e) {
        // 지금은 바로 아래 cause지만, Spring·Hibernate 버전에 따라 감싸는 깊이가 바뀌어도 찾도록 순회한다
        for (Throwable t = e; t != null; t = t.getCause()) {
            if (t instanceof ConstraintViolationException cve) {
                return CONSTRAINT.equalsIgnoreCase(cve.getConstraintName());
            }
        }
        return false;
    }
}
