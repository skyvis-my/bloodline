-- All clients race for the same posting and reversal, then for shared balance rows.
SELECT ledger.post('race','shared','USD','cash','sales',10);
SELECT ledger.reverse('race','undo','shared');
SELECT ledger.post('race',nextval('race_id')::text,'USD',
    CASE WHEN :client_id % 2 = 0 THEN 'cash' ELSE 'sales' END,
    CASE WHEN :client_id % 2 = 0 THEN 'sales' ELSE 'cash' END, 1);
