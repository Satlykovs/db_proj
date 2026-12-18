SELECT
    c.vin_number,
    c.brand,
    c.model,
    u.name AS owner,
    MAX(wo.started_at) AS last_service_date
FROM cars c
JOIN users u ON c.user_id = u.id
LEFT JOIN records r ON r.car_id = c.id
LEFT JOIN work_orders wo ON wo.record_id = r.id
GROUP BY c.vin_number, c.brand, c.model, u.name
HAVING MAX(wo.started_at) < NOW() - INTERVAL '1 year'
    OR MAX(wo.started_at) IS NULL
ORDER BY last_service_date ASC NULLS FIRST;