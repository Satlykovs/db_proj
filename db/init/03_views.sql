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
select * from v_auto_services_weekly_workload;