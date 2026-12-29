. ./start-medusa.sh
node medusa.mjs "$base" || { tail -10 "$work/medusa.log"; exit 1; }
psql -Xq -v ON_ERROR_STOP=1 -d medusa <<'SQL'
DO $$
BEGIN
    IF (SELECT count(*) FROM "order") <> 33
       OR (SELECT count(*) FROM order_cart) <> 33
       OR (SELECT count(*) FROM payment_session WHERE status='authorized') <> 33
       OR (SELECT sum(reserved_quantity) FROM inventory_level) IS DISTINCT FROM 33::numeric
    THEN RAISE EXCEPTION 'Medusa checkout evidence mismatch'; END IF;
    RAISE NOTICE 'Medusa verified 33 orders, authorized sessions and reserved units';
END $$;
SQL
