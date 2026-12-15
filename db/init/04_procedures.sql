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