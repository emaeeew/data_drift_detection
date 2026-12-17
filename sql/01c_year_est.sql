-- Восстановление года по порядковому номеру записи

UPDATE bank_clients
SET year_est = CASE
    WHEN seq_no <= 27690 THEN 2008
    WHEN seq_no <= 39130 THEN 2009
    ELSE 2010
END;

-- После заполнения запрещаем NULL
ALTER TABLE bank_clients
ALTER COLUMN year_est SET NOT NULL;