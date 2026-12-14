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