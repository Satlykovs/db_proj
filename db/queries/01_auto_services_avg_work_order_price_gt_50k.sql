-- 1 запрос в тз
select a_s.name, a_s.city, ROUND(AVG(w_o.total_price), 2) as avg_total_price from auto_services a_s
join records r ON a_s.id = r.auto_service_id
join work_orders w_o ON r.id = w_o.record_id
group by a_s.id
having AVG(w_o.total_price) > 50000;
