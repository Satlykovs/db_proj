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
BEGIN
    p_is_allowed := FALSE;

    <<check_block>>
    BEGIN
        SELECT lifts_count INTO v_total_lifts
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

        SELECT make_interval(mins => (COALESCE(AVG(standard_hours), 1.0) * 60)::INT)
        INTO v_duration
        FROM services
        WHERE category_id = p_category_id;

        SELECT COUNT(*) INTO v_busy_lifts
        FROM records r
        WHERE r.auto_service_id = p_auto_service_id
          AND r.status IN ('planned', 'confirmed')
          AND (p_record_id IS NULL OR r.id <> p_record_id)
          AND r.scheduled_at < p_datetime + v_duration
          AND r.scheduled_at + v_duration > p_datetime;

        IF v_busy_lifts >= v_total_lifts THEN
            p_message := FORMAT('Нельзя: нет свободных подъёмников на это время (занято %s из %s)',
                                v_busy_lifts, v_total_lifts);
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
          AND r.scheduled_at::DATE = p_datetime::DATE;

        IF v_count >= v_staff_count * 8 THEN
            p_message := FORMAT('Нельзя: исчерпан суточный лимит для специализации "%s" (максимум %s заказов на %s мастеров)',
                                v_req_spec, v_staff_count * 8, v_staff_count);
            EXIT check_block;
        END IF;

        SELECT COUNT(*) INTO v_count
        FROM records r
        JOIN service_categories sc ON sc.id = r.category_id
        WHERE r.auto_service_id = p_auto_service_id
          AND sc.required_specialization = v_req_spec
          AND r.status IN ('planned', 'confirmed')
          AND (p_record_id IS NULL OR r.id <> p_record_id)
          AND r.scheduled_at < p_datetime + v_duration
          AND r.scheduled_at + v_duration > p_datetime;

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

    IF v_status NOT IN ('planned', 'confirmed') THEN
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

