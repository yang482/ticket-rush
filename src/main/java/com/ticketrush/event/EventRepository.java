package com.ticketrush.event;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface EventRepository extends JpaRepository<Event, Long> {

    /**
     * 재고 확인과 차감을 쿼리 하나로 한다. DB가 행 락으로 순서를 지키므로 재고가 0 아래로 내려가지 않는다.
     *
     * @return 차감된 행 수. 0이면 매진이거나 공연이 없다.
     */
    @Modifying
    @Query("update Event e set e.remainingQuantity = e.remainingQuantity - 1"
            + " where e.id = :id and e.remainingQuantity > 0")
    int decreaseRemainingQuantityIfAvailable(@Param("id") Long id);
}
