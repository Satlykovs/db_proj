-- 1 представление в тз
drop view if exists v_auto_services_weekly_workload;
create view v_auto_services_weekly_workload as
select a_s.name,
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 1) as "Пн",
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 2) as "Вт",
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 3) as "Ср",
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 4) as "Чт",
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 5) as "Пт",
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 6) as "Сб",
COUNT(w_o.id) filter (where extract(ISODOW from w_o.started_at) = 7) as "Вс"
from auto_services a_s
left join records r ON a_s.id = r.auto_service_id
left join work_orders w_o ON r.id = w_o.record_id AND w_o.started_at >= now() - INTERVAL '1 month'
group by a_s.id;


DROP VIEW IF EXISTS v_staff_efficiency;
CREATE VIEW v_staff_efficiency AS
WITH staff_efficiency AS
(
    SELECT
        st.full_name                                                  AS staff_name,
        a_s.name                                                      AS service_name,
        ROUND(SUM(srv.standard_hours) / NULLIF(SUM(woi.hours), 0), 2) AS efficiency_ratio,
        DENSE_RANK() OVER (
            PARTITION BY a_s.id
            ORDER BY SUM(srv.standard_hours) / NULLIF(SUM(woi.hours), 0) DESC
        )                                                             AS rank_in_service
    FROM staff st
    JOIN auto_services    a_s ON a_s.id       = st.auto_service_id
    JOIN work_order_items woi ON woi.staff_id = st.id
    JOIN work_orders      wo  ON wo.id        = woi.work_order_id
    JOIN services         srv ON srv.id       = woi.service_id
    WHERE wo.status IN ('ready', 'issued') AND woi.hours > 0
    GROUP BY a_s.id, a_s.name, st.id, st.full_name
)
SELECT
    staff_name,
    service_name,
    efficiency_ratio
FROM staff_efficiency
WHERE rank_in_service = 1
ORDER BY service_name, efficiency_ratio DESC;


DROP VIEW IF EXISTS v_optimal_appointment_time;
CREATE VIEW v_optimal_appointment_time AS
WITH category_info AS (
    SELECT
        sc.id AS category_id,
        sc.name AS category_name,
        sc.required_specialization,
        ROUND(AVG(srv.standard_hours), 2) AS avg_duration
    FROM service_categories sc
    JOIN services srv ON srv.category_id = sc.id
    GROUP BY sc.id, sc.name, sc.required_specialization
),
branch_staff AS (
    SELECT
        auto_service_id,
        specialization,
        COUNT(*) AS staff_count
    FROM staff
    GROUP BY auto_service_id, specialization
),
all_possible_slots AS (
    SELECT
        a_s.id AS auto_service_id,
        a_s.name AS service_name,
        ci.category_id,
        ci.category_name,
        ci.required_specialization,
        ci.avg_duration,
        bs.staff_count,
        days.d AS day_num,
        hours.h AS hour_num
    FROM auto_services a_s
    CROSS JOIN category_info ci
    JOIN branch_staff bs ON bs.auto_service_id = a_s.id 
                        AND bs.specialization = ci.required_specialization
    CROSS JOIN generate_series(1, 7) AS days(d)
    CROSS JOIN generate_series(0, 23) AS hours(h)
    WHERE
        a_s.is_24_hours
        OR (
            EXTRACT(HOUR FROM a_s.open_time) < EXTRACT(HOUR FROM a_s.close_time)
            AND hours.h >= EXTRACT(HOUR FROM a_s.open_time)
            AND hours.h + ci.avg_duration <= EXTRACT(HOUR FROM a_s.close_time)
        )
        OR (
            EXTRACT(HOUR FROM a_s.open_time) > EXTRACT(HOUR FROM a_s.close_time)
            AND (
                (hours.h >= EXTRACT(HOUR FROM a_s.open_time) AND hours.h + ci.avg_duration <= EXTRACT(HOUR FROM a_s.close_time) + 24)
                OR
                (hours.h < EXTRACT(HOUR FROM a_s.close_time) AND hours.h + ci.avg_duration <= EXTRACT(HOUR FROM a_s.close_time))
            )
        )
),
slot_loads AS (
    SELECT
        sl.auto_service_id,
        sl.service_name,
        sl.category_id,
        sl.category_name,
        sl.required_specialization,
        sl.avg_duration,
        sl.staff_count,
        sl.day_num,
        sl.hour_num,
        COUNT(r.id) AS active_orders_count
    FROM all_possible_slots sl
    LEFT JOIN (
        SELECT
            r_in.id,
            r_in.auto_service_id,
            r_in.category_id,
            EXTRACT(ISODOW FROM r_in.scheduled_at) AS day_num,
            EXTRACT(HOUR FROM r_in.scheduled_at) AS start_hour,
            EXTRACT(HOUR FROM r_in.scheduled_at) + COALESCE(CEIL(sv.hours), 1) AS end_hour
        FROM records r_in
        LEFT JOIN (
            SELECT category_id, AVG(standard_hours) AS hours
            FROM services GROUP BY category_id
        ) sv ON sv.category_id = r_in.category_id
        WHERE r_in.status IN ('confirmed', 'done')
          AND r_in.scheduled_at >= NOW() - INTERVAL '1 month'
    ) r ON r.auto_service_id = sl.auto_service_id
       AND r.category_id = sl.category_id
       AND (
           (r.day_num = sl.day_num AND sl.hour_num >= r.start_hour AND sl.hour_num < r.end_hour)
           OR
           (r.end_hour > 24 AND sl.day_num = MOD(r.day_num, 7) + 1 AND sl.hour_num < (r.end_hour - 24))
       )
    GROUP BY sl.auto_service_id, sl.service_name, sl.category_id, sl.category_name,
             sl.required_specialization, sl.avg_duration, sl.staff_count, sl.day_num, sl.hour_num
),
ranked_slots AS (
    SELECT
        service_name,
        category_name,
        required_specialization,
        avg_duration,
        CASE day_num
            WHEN 1 THEN 'Понедельник'
            WHEN 2 THEN 'Вторник'
            WHEN 3 THEN 'Среда'
            WHEN 4 THEN 'Четверг'
            WHEN 5 THEN 'Пятница'
            WHEN 6 THEN 'Суббота'
            WHEN 7 THEN 'Воскресенье'
        END AS optimal_day,
        FORMAT('%s:00', LPAD(hour_num::TEXT, 2, '0')) AS optimal_time,
        active_orders_count AS current_load,
        DENSE_RANK() OVER (
            PARTITION BY auto_service_id, category_id
            ORDER BY active_orders_count ASC, day_num ASC, hour_num ASC
        ) AS rank_pos
    FROM slot_loads
    WHERE active_orders_count < staff_count
)
SELECT
    service_name,
    category_name,
    required_specialization,
    avg_duration,
    optimal_day,
    optimal_time,
    current_load
FROM ranked_slots
WHERE rank_pos = 1
ORDER BY service_name, category_name;
