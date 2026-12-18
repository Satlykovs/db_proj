-- 1 процедура по тз
CREATE OR REPLACE PROCEDURE p_check_possibility_record(
    p_auto_service_id INTEGER,
    p_category_id INTEGER,
    p_datetime TIMESTAMPTZ,
    OUT p_is_allowed BOOLEAN,
    OUT p_message TEXT,
    p_record_id BIGINT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_total_lifts INTEGER;
    v_busy_lifts INTEGER;
    v_duration INTERVAL;
    v_req_spec specialization;
    v_staff_count INTEGER;
    v_count INTEGER;
    v_open_time TIME;
    v_close_time TIME;
    v_is_24_hours BOOLEAN;
    v_is_overnight BOOLEAN;
    v_request_local TIMESTAMP;
    v_work_date DATE;
BEGIN
    p_is_allowed := FALSE;

    <<check_block>>
    BEGIN
        SELECT lifts_count, open_time, close_time, is_24_hours
        INTO v_total_lifts, v_open_time, v_close_time, v_is_24_hours
        FROM auto_services
        WHERE id = p_auto_service_id;

        IF NOT FOUND THEN
            p_message := 'Нельзя: автосервис не найден';
            EXIT check_block;
        END IF;

        SELECT required_specialization INTO v_req_spec
        FROM service_categories
        WHERE id = p_category_id;

        IF NOT FOUND THEN
            p_message := 'Нельзя: категория услуги не найдена';
            EXIT check_block;
        END IF;

        SELECT COALESCE(AVG(standard_hours), 1.0) * INTERVAL '1 hour'
        INTO v_duration
        FROM services
        WHERE category_id = p_category_id;

        IF v_is_24_hours IS NOT TRUE THEN

            IF v_open_time IS NULL
            OR v_close_time IS NULL
            OR v_open_time = v_close_time THEN
                p_is_allowed := FALSE;
                p_message := 'График работы автосервиса задан не корректно';
                EXIT check_block;
            END IF;

            v_request_local := p_datetime AT TIME ZONE 'UTC';
            v_work_date := v_request_local::DATE;
            v_is_overnight := v_open_time > v_close_time;

            IF v_is_overnight AND v_request_local::TIME < v_close_time THEN
                v_work_date := v_work_date - 1;
            END IF;

            IF v_request_local < v_work_date + v_open_time
            OR (p_datetime + v_duration) AT TIME ZONE 'UTC'
                > (v_work_date + v_is_overnight::INT) + v_close_time THEN
                p_is_allowed := FALSE;
                p_message := 'Время записи выходит за пределы рабочего времени автосервиса';
                EXIT check_block;
            END IF;

        END IF;     

        -- короче мне пофиг, что она по всей records смотрит, типо много...
        WITH base AS (
            SELECT
                COALESCE(wo.started_at, r.scheduled_at) AS s,
                COALESCE(
                    wo.ended_at,
                    COALESCE(wo.started_at, r.scheduled_at)
                    + COALESCE(NULLIF(w.hours, 0), sv.hours, 1.0) * INTERVAL '1 hour'
                ) AS e
            FROM records r
            LEFT JOIN work_orders wo ON wo.record_id = r.id
            LEFT JOIN (
                SELECT work_order_id, SUM(hours) AS hours
                FROM work_order_items
                GROUP BY work_order_id
            ) w ON w.work_order_id = wo.id
            LEFT JOIN (
                SELECT category_id, AVG(standard_hours) AS hours
                FROM services
                GROUP BY category_id
            ) sv ON sv.category_id = r.category_id
            WHERE r.auto_service_id = p_auto_service_id
            AND r.status IN ('planned', 'confirmed')
            AND (p_record_id IS NULL OR r.id <> p_record_id)
        ),
        busy AS (
            SELECT s, e
            FROM base
            WHERE s < p_datetime + v_duration
            AND e > p_datetime
        ),
        events AS (
            SELECT s AS t,  1 AS delta FROM busy
            UNION ALL
            SELECT e AS t, -1 AS delta FROM busy
        )
        SELECT COALESCE(MAX(running), 0) INTO v_busy_lifts
        FROM (
            SELECT SUM(delta) OVER (ORDER BY t, delta) AS running
            FROM events
        ) x;

        IF v_busy_lifts >= v_total_lifts THEN
            p_message := 'Нельзя: нет свободных подъёмников на это время';
            EXIT check_block;
        END IF;

        SELECT COUNT(*) INTO v_staff_count
        FROM staff
        WHERE auto_service_id = p_auto_service_id
          AND specialization = v_req_spec;

        IF v_staff_count = 0 THEN
            p_message := FORMAT('Нельзя: в сервисе нет мастеров специализации "%s"', v_req_spec);
            EXIT check_block;
        END IF;

        SELECT COUNT(*) INTO v_count
        FROM records r
        JOIN service_categories sc ON sc.id = r.category_id
        WHERE r.auto_service_id = p_auto_service_id
          AND sc.required_specialization = v_req_spec
          AND r.status IN ('planned', 'confirmed', 'done')
          AND (p_record_id IS NULL OR r.id <> p_record_id)
          AND (r.scheduled_at AT TIME ZONE 'UTC')::DATE = (p_datetime AT TIME ZONE 'UTC')::DATE;

        IF v_count >= v_staff_count * 8 THEN
            p_message := FORMAT('Нельзя: исчерпан суточный лимит для специализации "%s" (максимум %s заказов на %s мастеров)',
                                v_req_spec, v_staff_count * 8, v_staff_count);
            EXIT check_block;
        END IF;

        -- короче мне пофиг, что она по всей records смотрит, типо много...
        WITH base AS (
            SELECT
                COALESCE(wo.started_at, r.scheduled_at) AS s,
                COALESCE(
                    wo.ended_at,
                    COALESCE(wo.started_at, r.scheduled_at)
                    + COALESCE(NULLIF(w.hours, 0), sv.hours, 1.0) * INTERVAL '1 hour'
                ) AS e
            FROM records r
            JOIN service_categories sc ON sc.id = r.category_id
            LEFT JOIN work_orders wo ON wo.record_id = r.id
            LEFT JOIN (
                SELECT work_order_id, SUM(hours) AS hours
                FROM work_order_items
                GROUP BY work_order_id
            ) w ON w.work_order_id = wo.id
            LEFT JOIN (
                SELECT category_id, AVG(standard_hours) AS hours
                FROM services
                GROUP BY category_id
            ) sv ON sv.category_id = r.category_id
            WHERE r.auto_service_id = p_auto_service_id
            AND sc.required_specialization = v_req_spec
            AND r.status IN ('planned', 'confirmed')
            AND (p_record_id IS NULL OR r.id <> p_record_id)
        ),
        busy AS (
            SELECT s, e
            FROM base
            WHERE s < p_datetime + v_duration
            AND e > p_datetime
        ),
        events AS (
            SELECT s AS t,  1 AS delta FROM busy
            UNION ALL
            SELECT e AS t, -1 AS delta FROM busy
        )
        SELECT COALESCE(MAX(running), 0) INTO v_count
        FROM (
            SELECT SUM(delta) OVER (ORDER BY t, delta) AS running
            FROM events
        ) x;

        IF v_count >= v_staff_count THEN
            p_message := FORMAT('Нельзя: все мастера специализации "%s" (%s чел.) заняты на это время',
                                v_req_spec, v_staff_count);
            EXIT check_block;
        END IF;

        p_is_allowed := TRUE;
        p_message := 'Можно принять: подъёмник и мастер нужной специализации доступны.';
    END check_block;

    RAISE NOTICE '%', p_message;
END;
$$;

CREATE OR REPLACE FUNCTION trg_check_work_order_possibility()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_auto_service_id INTEGER;
    v_category_id INTEGER;
    v_status VARCHAR(20);
    v_is_allowed BOOLEAN;
    v_msg TEXT;
BEGIN
    SELECT auto_service_id, category_id, status
    INTO v_auto_service_id, v_category_id, v_status
    FROM records
    WHERE id = NEW.record_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Запись records с ID % не найдена', NEW.record_id;
    END IF;

    IF v_status IS DISTINCT FROM 'planned' THEN
        RAISE EXCEPTION 'Отказ при создании заказ-наряда! Запись в статусе "%"', v_status;
    END IF;

    CALL p_check_possibility_record(
        v_auto_service_id, v_category_id, NEW.started_at,
        v_is_allowed, v_msg, NEW.record_id
    );

    IF NOT v_is_allowed THEN
        RAISE EXCEPTION 'Отказ при создании заказ-наряда! %', v_msg;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS before_insert_work_order_check ON work_orders;

CREATE TRIGGER before_insert_work_order_check
BEFORE INSERT ON work_orders
FOR EACH ROW
EXECUTE FUNCTION trg_check_work_order_possibility();



CREATE OR REPLACE PROCEDURE p_send_maintenance_reminders()
LANGUAGE plpgsql
AS $$
DECLARE
    v_rec RECORD;
    v_sent_count INTEGER := 0;
BEGIN
    FOR v_rec IN
        WITH last_to AS (
            SELECT DISTINCT ON (r.car_id)
                r.car_id,
                wo.mileage_at_service,
                COALESCE(wo.ended_at, wo.started_at) AS last_to_at
            FROM records r
            JOIN work_orders wo ON wo.record_id = r.id
            JOIN work_order_items woi ON woi.work_order_id = wo.id
            JOIN services srv ON srv.id = woi.service_id
            JOIN service_categories sc ON sc.id = srv.category_id
            WHERE sc.name = 'Плановое ТО'
              AND wo.status = 'issued'
            ORDER BY r.car_id, COALESCE(wo.ended_at, wo.started_at) DESC
        ),
        expiring_warranties AS (
            SELECT
                r.car_id,
                STRING_AGG(
                    DISTINCT srv.name || ' (до ' || TO_CHAR(woi.warranty_expires_at, 'DD.MM.YYYY') || ')',
                    ', '
                ) AS warranty_details
            FROM work_order_items woi
            JOIN work_orders wo ON wo.id = woi.work_order_id
            JOIN records r ON r.id = wo.record_id
            JOIN cars c ON c.id = r.car_id
            JOIN services srv ON srv.id = woi.service_id
            WHERE wo.status = 'issued'
              AND woi.warranty_expires_at IS NOT NULL
              AND woi.warranty_expires_at BETWEEN NOW() AND NOW() + INTERVAL '30 days'
              AND (
                  woi.warranty_mileage_km = 0
                  OR c.mileage_km <= wo.mileage_at_service + woi.warranty_mileage_km
              )
            GROUP BY r.car_id
        ),
        candidates AS (
            SELECT
                c.id AS car_id,
                c.user_id,
                CONCAT_WS(
                    '; ',
                    CASE
                        WHEN lt.car_id IS NOT NULL AND (c.mileage_km - lt.mileage_at_service) > 10000
                        THEN FORMAT(
                            'Необходимо плановое ТО: пробег с последнего ТО составил %s км (> 10 000 км)',
                            c.mileage_km - lt.mileage_at_service
                        )
                    END,
                    CASE
                        WHEN lt.car_id IS NOT NULL AND lt.last_to_at < NOW() - INTERVAL '6 months'
                        THEN FORMAT(
                            'Необходимо плановое ТО: с последнего ТО (%s) прошло более 6 месяцев',
                            TO_CHAR(lt.last_to_at, 'DD.MM.YYYY')
                        )
                    END,
                    CASE
                        WHEN ew.car_id IS NOT NULL
                        THEN 'Контрольный осмотр по гарантии (истекает в ближайшие 30 дней): ' || ew.warranty_details
                    END
                ) AS reminder_message
            FROM cars c
            LEFT JOIN last_to lt ON lt.car_id = c.id
            LEFT JOIN expiring_warranties ew ON ew.car_id = c.id
            WHERE c.user_id IS NOT NULL
              AND (
                  (lt.car_id IS NOT NULL AND (c.mileage_km - lt.mileage_at_service) > 10000)
                  OR (lt.car_id IS NOT NULL AND lt.last_to_at < NOW() - INTERVAL '6 months')
                  OR ew.car_id IS NOT NULL
              )
              AND NOT EXISTS (
                  SELECT 1
                  FROM notifications n
                  WHERE n.car_id = c.id
                    AND n.created_at >= CURRENT_DATE
              )
        ),
        inserted AS (
            INSERT INTO notifications (user_id, car_id, message)
            SELECT user_id, car_id, reminder_message
            FROM candidates
            RETURNING user_id, car_id, message
        )
        SELECT
            u.name AS client_name,
            u.phone,
            c.brand,
            c.model,
            c.vin_number,
            i.message
        FROM inserted i
        JOIN users u ON u.id = i.user_id
        JOIN cars c ON c.id = i.car_id
        ORDER BY u.name, c.brand
    LOOP
        v_sent_count := v_sent_count + 1;
        RAISE NOTICE 'Клиент: % (%) | Авто: % % [%] | %',
            v_rec.client_name, v_rec.phone, v_rec.brand, v_rec.model, v_rec.vin_number, v_rec.message;
    END LOOP;

    IF v_sent_count = 0 THEN
        RAISE NOTICE 'Новых напоминаний на сегодня нет (либо уже отправлены).';
    ELSE
        RAISE NOTICE 'Итого отправлено напоминаний: %', v_sent_count;
    END IF;
END;
=======
CREATE OR REPLACE PROCEDURE p_send_maintenance_reminders()
LANGUAGE plpgsql
AS $$
DECLARE
    v_rec RECORD;
    v_sent_count INTEGER := 0;
BEGIN
    FOR v_rec IN
        WITH last_to AS (
            SELECT DISTINCT ON (r.car_id)
                r.car_id,
                wo.mileage_at_service,
                COALESCE(wo.ended_at, wo.started_at) AS last_to_at
            FROM records r
            JOIN work_orders wo ON wo.record_id = r.id
            JOIN work_order_items woi ON woi.work_order_id = wo.id
            JOIN services srv ON srv.id = woi.service_id
            JOIN service_categories sc ON sc.id = srv.category_id
            WHERE sc.name = 'Плановое ТО'
              AND wo.status = 'issued'
            ORDER BY r.car_id, COALESCE(wo.ended_at, wo.started_at) DESC
        ),
        expiring_warranties AS (
            SELECT
                r.car_id,
                STRING_AGG(
                    DISTINCT srv.name || ' (до ' || TO_CHAR(woi.warranty_expires_at, 'DD.MM.YYYY') || ')',
                    ', '
                ) AS warranty_details
            FROM work_order_items woi
            JOIN work_orders wo ON wo.id = woi.work_order_id
            JOIN records r ON r.id = wo.record_id
            JOIN cars c ON c.id = r.car_id
            JOIN services srv ON srv.id = woi.service_id
            WHERE wo.status = 'issued'
              AND woi.warranty_expires_at IS NOT NULL
              AND woi.warranty_expires_at BETWEEN NOW() AND NOW() + INTERVAL '30 days'
              AND (
                  woi.warranty_mileage_km = 0
                  OR c.mileage_km <= wo.mileage_at_service + woi.warranty_mileage_km
              )
            GROUP BY r.car_id
        ),
        candidates AS (
            SELECT
                c.id AS car_id,
                c.user_id,
                CONCAT_WS(
                    '; ',
                    CASE
                        WHEN lt.car_id IS NOT NULL AND (c.mileage_km - lt.mileage_at_service) > 10000
                        THEN FORMAT(
                            'Необходимо плановое ТО: пробег с последнего ТО составил %s км (> 10 000 км)',
                            c.mileage_km - lt.mileage_at_service
                        )
                    END,
                    CASE
                        WHEN lt.car_id IS NOT NULL AND lt.last_to_at < NOW() - INTERVAL '6 months'
                        THEN FORMAT(
                            'Необходимо плановое ТО: с последнего ТО (%s) прошло более 6 месяцев',
                            TO_CHAR(lt.last_to_at, 'DD.MM.YYYY')
                        )
                    END,
                    CASE
                        WHEN ew.car_id IS NOT NULL
                        THEN 'Контрольный осмотр по гарантии (истекает в ближайшие 30 дней): ' || ew.warranty_details
                    END
                ) AS reminder_message
            FROM cars c
            LEFT JOIN last_to lt ON lt.car_id = c.id
            LEFT JOIN expiring_warranties ew ON ew.car_id = c.id
            WHERE c.user_id IS NOT NULL
              AND (
                  (lt.car_id IS NOT NULL AND (c.mileage_km - lt.mileage_at_service) > 10000)
                  OR (lt.car_id IS NOT NULL AND lt.last_to_at < NOW() - INTERVAL '6 months')
                  OR ew.car_id IS NOT NULL
              )
              AND NOT EXISTS (
                  SELECT 1
                  FROM notifications n
                  WHERE n.car_id = c.id
                    AND n.created_at >= CURRENT_DATE
              )
        ),
        inserted AS (
            INSERT INTO notifications (user_id, car_id, message)
            SELECT user_id, car_id, reminder_message
            FROM candidates
            RETURNING user_id, car_id, message
        )
        SELECT
            u.name AS client_name,
            u.phone,
            c.brand,
            c.model,
            c.vin_number,
            i.message
        FROM inserted i
        JOIN users u ON u.id = i.user_id
        JOIN cars c ON c.id = i.car_id
        ORDER BY u.name, c.brand
    LOOP
        v_sent_count := v_sent_count + 1;
        RAISE NOTICE 'Клиент: % (%) | Авто: % % [%] | %',
            v_rec.client_name, v_rec.phone, v_rec.brand, v_rec.model, v_rec.vin_number, v_rec.message;
    END LOOP;

    IF v_sent_count = 0 THEN
        RAISE NOTICE 'Новых напоминаний на сегодня нет (либо уже отправлены).';
    ELSE
        RAISE NOTICE 'Итого отправлено напоминаний: %', v_sent_count;
    END IF;
END;
$$;