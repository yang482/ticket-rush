TRUNCATE TABLE reservation RESTART IDENTITY;
UPDATE event SET remaining_quantity = total_quantity WHERE id = 1;
