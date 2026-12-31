-- Lane: p11_aftersales + p19_workflow, Store scope (LOADED path).
--
-- native/install.sh:5 applies native/admin/*/*.sql and skips only native/admin/p[0-9][0-9]_*
-- (p13/p19 excepted), so this file reaches every run.sh and native/migration/verify.sh schema. It
-- is built to stay install-safe under ON_ERROR_STOP=1: it creates no relation, so
-- native/checks/storage.sql, which forbids only relkind r/p/m/f in shop, is unaffected, and it
-- calls no other function, so nothing from native/admin/ops is resolved before that directory
-- loads. Its LANGUAGE sql body resolves names at CREATE time against the Medusa tables that
-- prototype/medusa/schema.sql files before install_commerce_schema runs (run.sh:200 then
-- :211/:214; native/migration/verify.sh:36 then :38), which is deliberate: a renamed column fails
-- the shared install loudly instead of rotting into a predicate that silently returns nothing.
--
-- The Store after-sales surface is already served: POST /store/returns runs
-- shop.return_create -> shop.store_return_items (native/sql/64_returns.sql), GET /store/locales
-- runs shop.locale_list (native/sql/69_support.sql) and GET /store/regions/{id} with
-- fields=*payment_providers runs the region projection in native/admin/pricing/stores.sql.
-- The paired Store bodies live in upstream/parity/aftersales-store-{locales,regions}/ and
-- upstream/parity/store-returns/.
--
-- What the lane is short of is a ledger assertion. Cancellation writes one credit line per
-- succeeded refund (native/sql/50_fulfill.sql:66-77) but the refund path itself writes none, so
-- a return or a standalone refund leaves credit_line_total behind refunded_total until the order
-- is cancelled. This predicate states the invariant the fix has to land against: refunds never
-- outrun what was captured, and refund-sourced credit lines never outrun the refunds. Nothing
-- calls it yet; the runner is a three-line file in native/checks/, which run.sh:390 already globs
-- as a proof (handoff P6).
CREATE FUNCTION shop.aftersales_credit_balance(t text, order_key text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH held AS (
        SELECT coalesce(sum(c.amount), 0) AS captured
        FROM public.capture c
        JOIN public.payment p ON p.id = c.payment_id AND p.deleted_at IS NULL
        JOIN public.order_payment_collection l ON l.payment_collection_id = p.payment_collection_id
            AND l.deleted_at IS NULL
        WHERE l.order_id = order_key AND c.deleted_at IS NULL
    ), refunded AS (
        SELECT coalesce(sum(r.amount), 0) AS refunded
        FROM public.refund r
        JOIN public.payment p ON p.id = r.payment_id AND p.deleted_at IS NULL
        JOIN public.order_payment_collection l ON l.payment_collection_id = p.payment_collection_id
            AND l.deleted_at IS NULL
        WHERE l.order_id = order_key AND r.deleted_at IS NULL AND r.status = 'succeeded'
    ), credited AS (
        SELECT coalesce(sum(c.amount), 0) AS credited,
               coalesce(sum(c.amount) FILTER (WHERE c.reference = 'refund'), 0) AS refund_credit
        FROM public.order_credit_line c
        WHERE c.order_id = order_key AND c.deleted_at IS NULL
    )
    SELECT jsonb_build_object(
        'captured_total', held.captured, 'refunded_total', refunded.refunded,
        'credited_total', credited.credited, 'refund_credit_total', credited.refund_credit,
        'over_captured', refunded.refunded > held.captured OR credited.credited > held.captured,
        'credit_past_refunds', credited.refund_credit > refunded.refunded,
        'balanced', refunded.refunded <= held.captured
            AND credited.refund_credit <= refunded.refunded
    )
    FROM public."order" placed
    CROSS JOIN held CROSS JOIN refunded CROSS JOIN credited
    WHERE placed.id = order_key AND placed.deleted_at IS NULL
      AND NOT placed.is_draft_order AND placed.metadata->>'tenant' = t;
$$;
