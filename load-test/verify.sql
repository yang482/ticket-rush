-- oversold > 0       : 초과 판매
-- stock_mismatch <> 0: 차감된 재고와 예매 건수가 다름 (갱신 유실)
SELECT e.total_quantity,
       e.remaining_quantity,
       COUNT(r.id)                                             AS reserved,
       GREATEST(COUNT(r.id) - e.total_quantity, 0)             AS oversold,
       COUNT(r.id) - (e.total_quantity - e.remaining_quantity) AS stock_mismatch
FROM event e
LEFT JOIN reservation r ON r.event_id = e.id
WHERE e.id = 1
GROUP BY e.id, e.total_quantity, e.remaining_quantity;
