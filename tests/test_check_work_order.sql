BEGIN;
SET TIME ZONE 'UTC';

-- ===== Тестовые данные =====
INSERT INTO auto_services (id, name, address, city, lifts_count, specialization, open_time, close_time, is_24_hours) VALUES
    (900001, 'TEST Сервис 1: 1 подъёмник, 2 моториста', 'addr', 'city', 1, 'universal', NULL, NULL, TRUE),
    (900002, 'TEST Сервис 2: 5 подъёмников, 1 моторист', 'addr', 'city', 5, 'universal', NULL, NULL, TRUE),
    (900003, 'TEST Сервис 3: 5 подъёмников, нет мастеров', 'addr', 'city', 5, 'universal', NULL, NULL, TRUE);

INSERT INTO cars (id, vin_number, brand, model, manufacture_year, mileage_km, fuel_type)
VALUES (900001, 'TESTVIN0000000001', 'VW', 'Golf', 2020, 1000, 'petrol');

INSERT INTO service_categories (id, name, required_specialization)
VALUES (900001, 'TEST category oil', 'motorist');

INSERT INTO services (id, category_id, name, base_price, standard_hours)
VALUES (900001, 900001, 'TEST Oil change', 50, 1.0);

INSERT INTO staff (id, auto_service_id, full_name, specialization, grade, hourly_rate) VALUES
    (900001, 900001, 'TEST Мастер 1', 'motorist', 4, 20),
    (900002, 900001, 'TEST Мастер 2', 'motorist', 4, 20),
    (900003, 900002, 'TEST Мастер 3', 'motorist', 4, 20);

INSERT INTO records (id, auto_service_id, car_id, category_id, scheduled_at, status) VALUES
    (900001, 900001, 900001, 900001, '2030-01-10 10:00+00', 'planned'),
    (900002, 900002, 900001, 900001, '2030-01-10 10:00+00', 'planned');

INSERT INTO records (id, auto_service_id, car_id, category_id, scheduled_at, status)
SELECT 900002 + g, 900002, 900001, 900001, timestamptz '2030-01-11 07:00+00' + g * interval '1 hour', 'planned'
FROM generate_series(1, 8) g;

INSERT INTO records (id, auto_service_id, car_id, category_id, scheduled_at, status) VALUES
    (900020, 900001, 900001, 900001, '2030-01-20 10:00+00', 'planned'),
    (900021, 900001, 900001, 900001, '2030-01-20 10:00+00', 'planned'),
    (900022, 900001, 900001, 900001, '2030-01-21 10:00+00', 'cancelled'),
    (900023, 900001, 900001, 900001, '2030-01-22 10:00+00', 'planned');

INSERT INTO auto_services (
    id, name, address, city, lifts_count, specialization,
    open_time, close_time, is_24_hours
)
VALUES (
    900004,
    'TEST Сервис 4: ночной график',
    'addr',
    'city',
    2,
    'universal',
    '22:00',
    '06:00',
    FALSE
);

-- ===== Тесты процедуры =====

-- 1. Ожидаем: Можно (сервис 1, день пустой)
CALL p_check_possibility_record(900001, 900001, '2030-01-09 10:00+00', NULL, NULL);

-- 2. Ожидаем: автосервис не найден
CALL p_check_possibility_record(2000000000, 900001, '2030-01-09 10:00+00', NULL, NULL);

-- 3. Ожидаем: категория услуги не найдена
CALL p_check_possibility_record(900001, 2000000000, '2030-01-09 10:00+00', NULL, NULL);

-- 4. Ожидаем: в сервисе нет мастеров специализации "motorist"
CALL p_check_possibility_record(900003, 900001, '2030-01-09 10:00+00', NULL, NULL);

-- 5. Ожидаем: нет свободных подъёмников (занято 1 из 1)
CALL p_check_possibility_record(900001, 900001, '2030-01-10 10:30+00', NULL, NULL);

-- 6. Граничный случай, ожидаем: Можно (запись 10:00-11:00, новая начинается ровно в 11:00)
CALL p_check_possibility_record(900001, 900001, '2030-01-10 11:00+00', NULL, NULL);

-- 7. Ожидаем: Можно (запись 900001 исключается из проверки, не блокирует саму себя)
CALL p_check_possibility_record(900001, 900001, '2030-01-10 10:00+00', NULL, NULL, 900001);

-- 8. Ожидаем: все мастера специализации "motorist" (1 чел.) заняты
CALL p_check_possibility_record(900002, 900001, '2030-01-10 10:30+00', NULL, NULL);

-- 9. Ожидаем: исчерпан суточный лимит (максимум 8 заказов на 1 мастера)
CALL p_check_possibility_record(900002, 900001, '2030-01-11 20:00+00', NULL, NULL);

-- 10. Ночной график 22:00-06:00.
-- Ожидаем: отказ, поскольку 12:00 не входит в рабочее время.
CALL p_check_possibility_record(
    900004,
    900001,
    '2030-01-10 12:00+00',
    NULL,
    NULL
);


-- ===== Тесты триггера =====

-- Ожидаем: заблокировано, запись не найдена
DO $$
BEGIN
    INSERT INTO work_orders (record_id, started_at, status, mileage_at_service)
    VALUES (9000000000, '2030-01-22 10:00+00', 'accepted', 1000);
    RAISE NOTICE 'ТЕСТ 10: вставлено (ОШИБКА теста)';
EXCEPTION 
    WHEN raise_exception THEN
        RAISE NOTICE 'ТЕСТ 10: заблокировано: %', SQLERRM;
END $$;

-- Ожидаем: заблокировано, запись в статусе "cancelled"
DO $$
BEGIN
    INSERT INTO work_orders (record_id, started_at, status, mileage_at_service)
    VALUES (900022, '2030-01-21 10:00+00', 'accepted', 1000);
    RAISE NOTICE 'ТЕСТ 11: вставлено (ОШИБКА теста)';
EXCEPTION 
    WHEN raise_exception THEN
        RAISE NOTICE 'ТЕСТ 11: заблокировано: %', SQLERRM;
END $$;

-- Ожидаем: заблокировано, нет свободных подъёмников (запись 900020 уже занимает единственный)
DO $$
BEGIN
    INSERT INTO work_orders (record_id, started_at, status, mileage_at_service)
    VALUES (900021, '2030-01-20 10:00+00', 'accepted', 1000);
    RAISE NOTICE 'ТЕСТ 12: вставлено (ОШИБКА теста)';
EXCEPTION 
    WHEN raise_exception THEN
        RAISE NOTICE 'ТЕСТ 12: заблокировано: %', SQLERRM;
END $$;

-- Ожидаем: вставлено успешно
DO $$
BEGIN
    INSERT INTO work_orders (record_id, started_at, status, mileage_at_service)
    VALUES (900023, '2030-01-22 10:00+00', 'accepted', 1000);
    RAISE NOTICE 'ТЕСТ 13: вставлено успешно';
EXCEPTION 
    WHEN raise_exception THEN
        RAISE NOTICE 'ТЕСТ 13: заблокировано (ОШИБКА теста): %', SQLERRM;
END $$;

ROLLBACK;
