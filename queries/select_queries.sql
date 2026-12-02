-- 1 запрос в тз
select a_s.name, a_s.city, AVG(w_o.total_price) as avg_total_price from auto_services a_s
join records r ON a_s.id = r.auto_service_id
join work_orders w_o ON r.id = w_o.record_id
group by a_s.id
having AVG(w_o.total_price) > 50000;

-- 2 запрос в тз
select s.full_name, s.specialization, COUNT(DISTINCT w_o_i.work_order_id) as work_finished from staff s 
join work_order_items w_o_i ON w_o_i.staff_id = s.id
join work_orders w_o ON w_o_i.work_order_id = w_o.id
where s.rating > 4.7 AND w_o.ended_at >= NOW() - INTERVAL '1 month' AND w_o.status = 'issued'
group by s.id
having COUNT(DISTINCT  w_o_i.work_order_id) > 30;