package com.ticketrush.reservation;

import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.ResponseStatus;

@ResponseStatus(HttpStatus.CONFLICT)
public class SoldOutException extends RuntimeException {

    public SoldOutException() {
        // 매진은 자주 발생하는 정상 흐름이므로 스택 트레이스를 만들지 않는다
        super("매진되었습니다", null, false, false);
    }
}
