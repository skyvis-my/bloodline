-- Run after the native lifecycle trial and before the aftersales fixtures.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
BEGIN
    PERFORM shop.api_error(400, 'not_allowed', 'private promotion detail');
    RAISE EXCEPTION 'Validator returned without refusing the request';
EXCEPTION WHEN SQLSTATE 'BC400' THEN
    IF SQLERRM <> 'Commerce command refused' THEN
        RAISE EXCEPTION 'Validator exposed internal details';
    END IF;
END $$;

DO $$
DECLARE
    relation regclass;
BEGIN
    IF EXISTS (
        SELECT FROM critical.commands c LEFT JOIN critical.journal j
        USING (command_id, tenant, subject, operation, resource) WHERE j.seq IS NULL
    ) THEN
        RAISE EXCEPTION 'Missing or mismatched command journal';
    END IF;
    IF NOT EXISTS (SELECT FROM critical.journal WHERE operation = 'checkout')
       OR EXISTS (SELECT FROM critical.journal j WHERE j.operation = 'checkout'
           AND shop.ops_audit_document(j, ARRAY['resource_type'])->>'resource_type' IS DISTINCT FROM 'order')
       OR shop.ops_resource_type('POST', '/admin/orders/order_1') IS DISTINCT FROM 'order'
       OR shop.ops_resource_type('DELETE', '/store/orders/order_1') IS DISTINCT FROM 'order'
       OR shop.ops_resource_type('POST', '/admin/products/tea/stock') IS NOT NULL THEN
        RAISE EXCEPTION 'Unexpected audit resource type';
    END IF;
    IF EXISTS (
        SELECT date_trunc('hour',created_at,'UTC'),
            CASE WHEN operation IN ('POST','DELETE','checkout') THEN operation ELSE 'other' END,
            count(*), count(command_id) FROM critical.journal GROUP BY 1,2
        EXCEPT ALL SELECT hour, operation, committed, keyed FROM critical.command_metrics
    ) THEN
        RAISE EXCEPTION 'Command metrics disagree with committed journal entries';
    END IF;
    IF (SELECT count(*) FROM critical.commands
        WHERE (tenant, subject, operation, resource) = ('demo', 'admin', 'POST', '/admin/products/tea/stock')
          AND request_key IN ('receive-tea', 'receive-more')) <> 2
       OR (SELECT count(*) FROM critical.journal WHERE resource = '/admin/products/tea/stock') <> 2 THEN
        RAISE EXCEPTION 'Expected one journal entry per committed restock';
    END IF;

    -- The HTTP trial retries one grant and submits a second independent grant.
    -- Read persisted balances after restart, independently of the response projection.
    IF (SELECT count(*) FROM critical.commands
        WHERE (tenant, subject, operation, resource) = ('demo', 'admin', 'POST', '/admin/store-credit-accounts')
          AND request_key IN ('credit-grant', 'credit-fresh')) <> 2
       OR (SELECT count(*) FROM critical.journal WHERE resource = '/admin/store-credit-accounts') <> 2
       OR (SELECT count(*) FROM public.customer
           WHERE deleted_at IS NULL AND has_account AND metadata->>'tenant' = 'demo'
             AND metadata->>'subject' = 'alice'
             AND metadata->'credit' @> '{"subject":"alice","currency":"usd","balance":5000,"granted":5000}') <> 1 THEN
        RAISE EXCEPTION 'Expected two committed USD grants and a 5000-cent balance after restart';
    END IF;

    FOREACH relation IN ARRAY ARRAY[
        'critical.commands'::regclass, 'critical.responses'::regclass, 'critical.journal'::regclass,
        'critical.evidence'::regclass, 'public.capture'::regclass, 'public.order_credit_line'::regclass
    ] LOOP
        IF has_any_column_privilege('shop', relation, 'UPDATE')
           OR has_table_privilege('shop', relation, 'DELETE,TRUNCATE') THEN
            RAISE EXCEPTION 'Shop can mutate evidence in %', relation;
        END IF;
    END LOOP;
    IF NOT has_table_privilege('shop', 'public.capture', 'SELECT')
       OR NOT has_table_privilege('shop', 'public.capture', 'INSERT') THEN
        RAISE EXCEPTION 'Shop cannot read or append capture evidence';
    END IF;

    FOREACH relation IN ARRAY ARRAY['public.region_country'::regclass, 'public.currency'::regclass] LOOP
        IF has_any_column_privilege('shop', relation, 'INSERT,UPDATE')
           OR has_table_privilege('shop', relation, 'DELETE,TRUNCATE')
           OR NOT has_table_privilege('shop', relation, 'SELECT') THEN
            RAISE EXCEPTION 'Shop needs read-only access to reference data in %', relation;
        END IF;
    END LOOP;
    IF has_function_privilege('shop', 'provider_payment.request_void(text,text)', 'EXECUTE')
       OR has_function_privilege('shop', 'provider_payment.finish(text,uuid,integer,text)', 'EXECUTE')
       OR NOT has_function_privilege('shop_worker', 'provider_payment.finish(text,uuid,integer,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'Provider reversal or settlement permissions mismatch';
    END IF;
END $$;

COMMIT;

BEGIN;
SET LOCAL ROLE shop;

DO $$
DECLARE
    width integer;
    prefix text;
    fixture jsonb;
    saved jsonb;
BEGIN
    FOREACH width IN ARRAY ARRAY[1,16] LOOP
        prefix := 'option-evidence-' || width || '-';
        SELECT jsonb_agg(
            jsonb_build_object('title', prefix || n, 'values', jsonb_build_array('x', 'y')) ORDER BY n)
        INTO fixture FROM generate_series(1, width) n;
        saved := shop.api_optionbatch_products_id_options_batch('demo', 'admin', 'tea', '', '',
            jsonb_build_object('add', fixture, 'remove', '[]'::jsonb));
        IF (SELECT count(*) FROM jsonb_array_elements(saved #> '{product,options}') option
            WHERE starts_with(option->>'id', prefix)) <> width THEN
            RAISE EXCEPTION 'Option batch response lost rows at width %', width;
        END IF;

        IF (SELECT count(*) FROM public.product_option o
            WHERE o.metadata->>'tenant' = 'demo' AND o.deleted_at IS NULL
              AND starts_with(o.metadata->>'external_id', prefix)) <> width
           OR EXISTS (
                SELECT FROM generate_series(1, width) n
                LEFT JOIN public.product_option o ON o.metadata @> jsonb_build_object(
                    'tenant', 'demo', 'external_id', prefix || n) AND o.deleted_at IS NULL
                LEFT JOIN public.product_product_option link ON link.product_option_id = o.id
                    AND link.product_id = 'tea' AND link.deleted_at IS NULL
                LEFT JOIN public.product_option_value value ON value.option_id = o.id AND value.deleted_at IS NULL
                LEFT JOIN public.product_product_option_value choice ON choice.product_option_value_id = value.id
                    AND choice.product_product_option_id = link.id AND choice.deleted_at IS NULL
                GROUP BY n
                HAVING array_agg(value.value ORDER BY value.value) FILTER (WHERE choice.id IS NOT NULL)
                    IS DISTINCT FROM ARRAY['x','y']
                   OR count(value.id) <> 2
           ) THEN
            RAISE EXCEPTION 'Option batch did not persist both choices for each linked option at width %', width;
        END IF;
    END LOOP;

    BEGIN
        PERFORM shop.api_optionbatch_products_id_options_batch('demo', 'admin', 'tea', '', '',
            '{"add":[{"title":"option-evidence-abort","values":["x","y"]},"option-evidence-missing"],"remove":[]}');
        RAISE EXCEPTION 'Option batch accepted a missing definition';
    EXCEPTION WHEN SQLSTATE 'BC404' THEN
        NULL;
    END;
    IF EXISTS (SELECT FROM public.product_option
        WHERE metadata @> '{"tenant":"demo","external_id":"option-evidence-abort"}') THEN
        RAISE EXCEPTION 'Rejected option batch retained a new definition';
    END IF;
END $$;

ROLLBACK;
