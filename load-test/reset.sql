-- run.sh가 -v stock=값 으로 넘긴다 (기본 1000)
TRUNCATE TABLE reservation RESTART IDENTITY;
UPDATE event SET total_quantity = :stock, remaining_quantity = :stock WHERE id = 1;
