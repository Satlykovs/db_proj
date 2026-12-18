SELECT
    p.name AS part_name,
    a_s.name AS service_name,
    st.stock_quantity AS current_stock,
    st.min_stock
FROM auto_service_storage st
JOIN parts p ON p.id = st.part_id
JOIN auto_services a_s ON a_s.id = st.auto_service_id
WHERE st.stock_quantity < st.min_stock
ORDER BY a_s.name, st.stock_quantity ASC;