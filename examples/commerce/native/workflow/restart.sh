# Sourced by run.sh after the fixture commits, before the ordinary native
# assertions. Both processes belong to this run's disposable workspace.
case ${work:-} in /tmp/commerce.????????) ;; *) echo 'Expected a temporary commerce workspace' >&2; exit 1 ;; esac
[ -f "$work/db/postmaster.pid" ] && [ -x "$work/server" ] || exit 1
cp native/workflow/restart*.blood "$build/storefront/trials/"
commerce_blood build storefront.restart.main --release -o "$work/replay"
restart_snapshot() {
    psql -XqAt -v ON_ERROR_STOP=1 -f native/workflow/recovery.sql
}
restart_snapshot >"$work/before-restart"
kill -KILL "$pid"
wait "$pid" 2>/dev/null || true
pid=
# Preserve the fault-injection sequence counters used by the dispatch check.
# Keep the client connected until the server stops, so the shipment cannot
# be rolled back by a normal disconnect before crash recovery is exercised.
RESTART_DB="$work/db" psql -Xq -v ON_ERROR_STOP=1 <<'SQL'
CHECKPOINT;
BEGIN;
DO $$
DECLARE
    pending text;
BEGIN
    SELECT resource INTO STRICT pending FROM critical.commands
    WHERE (tenant,subject,operation,request_key) = ('demo','alice','checkout','recover-tea');
    PERFORM shop.fulfill('demo','admin',pending,'{"status":"shipped"}');
    IF NOT EXISTS (SELECT FROM place_order.execution e JOIN place_order.transition x ON x.execution_id = e.id
                   WHERE e.cart_id = pending AND e.tenant = 'demo' AND x.revision = e.revision
                     AND x.step = 'fulfillment' AND x.outcome = 'created' AND x.effect_id = 'ful_' || pending) THEN
        RAISE EXCEPTION 'Expected a pending shipment before interruption';
    END IF;
END $$;
\! pg_ctl -D "$RESTART_DB" -m immediate -w stop
SQL
pg_ctl -D "$work/db" -l "$work/log" -o "-h 127.0.0.1 -p $PGPORT -k $work" -w start
restart_snapshot >"$work/recovered"
cmp "$work/before-restart" "$work/recovered"
PGPASSWORD= MARKET_URL="postgresql://shop:$password@127.0.0.1:$PGPORT/postgres?sslmode=disable" "$work/server" >>"$server_out" &
pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 -H 'Authorization: Bearer alice' "$shop_base/store/products" >/dev/null
kill -0 "$pid"
restart_order=$(psql -XqAt -v ON_ERROR_STOP=1 -c "SELECT resource FROM critical.commands WHERE (tenant,subject,operation,request_key)=('demo','alice','checkout','place-tea')")
restart_session=$(psql -XqAt -v ON_ERROR_STOP=1 -c 'SELECT payment_session_id FROM public.payment')
PGPASSWORD= MARKET_RESTART_ORDER="$restart_order" MARKET_RESTART_SESSION="$restart_session" "$work/replay"
restart_snapshot >"$work/after-restart"
cmp "$work/before-restart" "$work/after-restart"
echo 'Verified interrupted shipment rollback and checkout, capture, refund, shipment and delivery replay after restart'
