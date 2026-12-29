ALTER TABLE market.drafts
    DROP CONSTRAINT drafts_status_check,
    DROP CONSTRAINT drafts_items_check,
    ADD CHECK (jsonb_typeof(items)='array' AND jsonb_array_length(items)<=20),
    ADD CHECK (status IN ('open','editing','requested','completed','cancelled')),
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version>0),
    ADD COLUMN pending jsonb,
    ADD COLUMN details jsonb NOT NULL DEFAULT '{}',
    ADD COLUMN shipping_methods jsonb NOT NULL DEFAULT '[]',
    ADD COLUMN promo_codes jsonb NOT NULL DEFAULT '[]',
    ADD COLUMN order_id text,
    ADD FOREIGN KEY (tenant,order_id) REFERENCES market.orders(tenant,id);

CREATE FUNCTION market.draft_edit(t text, draft text, op text, target text, data jsonb, currency_code text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    d market.drafts%ROWTYPE;
    work jsonb;
    lines jsonb;
    line jsonb;
    patch jsonb;
    pos integer;
    price bigint;
    product text;
    title text;
    amount numeric;
    promo text;
    fields text[];
BEGIN
    SELECT * INTO STRICT d FROM market.drafts WHERE tenant=t AND id=draft;
    IF jsonb_typeof(data)<>'object' THEN RETURN 'invalid'; END IF;
    IF op='update' THEN
        IF data='{}' OR data-ARRAY['email','customer_id','shipping_address','billing_address','metadata','locale']<>'{}'
           OR EXISTS (SELECT FROM jsonb_each(data) WHERE CASE
               WHEN key IN ('metadata','shipping_address','billing_address') THEN jsonb_typeof(value)<>'object'
               ELSE jsonb_typeof(value)<>'string' OR btrim(value#>>'{}')='' END)
           OR (data ? 'customer_id' AND data->>'customer_id' !~ '^[a-zA-Z0-9_-]{1,64}$')
        THEN RETURN 'invalid'; END IF;
        IF data ? 'customer_id' AND NOT EXISTS (SELECT FROM market.customers WHERE tenant=t AND subject=data->>'customer_id')
        THEN RETURN 'missing'; END IF;
        UPDATE market.drafts SET details=details||data,subject=coalesce(data->>'customer_id',subject)
            WHERE tenant=t AND id=draft;
        RETURN 'ok';
    ELSIF op='begin' THEN
        work := jsonb_build_object('items',d.items,'subtotal',d.subtotal,
            'shipping_methods',d.shipping_methods,'promo_codes',d.promo_codes);
    ELSIF op='cancel' THEN work := NULL;
    ELSIF op='request' THEN RETURN 'ok';
    ELSIF op='confirm' THEN
        UPDATE market.drafts SET pending=NULL,subtotal=(pending->>'subtotal')::bigint,
            items=coalesce((SELECT jsonb_agg(a-'action_id' ORDER BY n) FROM jsonb_array_elements(pending->'items') WITH ORDINALITY e(a,n)),'[]'),
            shipping_methods=coalesce((SELECT jsonb_agg(a-'action_id') FROM jsonb_array_elements(pending->'shipping_methods') a),'[]'),
            promo_codes=pending->'promo_codes' WHERE tenant=t AND id=draft;
        RETURN 'ok';
    ELSE
        work := d.pending;
        IF work IS NULL THEN RETURN 'conflict'; END IF;
        IF op IN ('add_promo','remove_promo') THEN
            IF data-'promo_codes'<>'{}' OR jsonb_typeof(data->'promo_codes') IS DISTINCT FROM 'array' THEN RETURN 'invalid'; END IF;
            IF jsonb_array_length(data->'promo_codes')<>1 OR jsonb_typeof(data->'promo_codes'->0)<>'string' THEN RETURN 'invalid'; END IF;
            promo := data->'promo_codes'->>0;
            IF op='add_promo' THEN
                IF work->'promo_codes'<>'[]' THEN RETURN 'conflict'; END IF;
                IF NOT EXISTS (SELECT FROM market.price_rules WHERE tenant=t AND id=promo AND active)
                   AND NOT EXISTS (SELECT FROM market.campaigns WHERE tenant=t AND id=promo AND status='active')
                THEN RETURN 'missing'; END IF;
                work := work||data;
            ELSE
                IF work->'promo_codes'<>data->'promo_codes' THEN RETURN 'missing'; END IF;
                work := work||'{"promo_codes":[]}';
            END IF;
        ELSIF op LIKE '%_ship' THEN
            lines := work->'shipping_methods';
            IF op='add_ship' THEN
                IF lines<>'[]' THEN RETURN 'conflict'; END IF;
                line := jsonb_build_object('id','ship_'||gen_random_uuid()::text);
            ELSE
                line := lines->0;
                IF (CASE WHEN op IN ('set_ship','drop_ship') THEN line->>'id' ELSE line->>'action_id' END)
                   IS DISTINCT FROM target THEN RETURN 'missing'; END IF;
            END IF;
            IF op='remove_ship' THEN
                lines := d.shipping_methods;
            ELSIF op='drop_ship' THEN lines := '[]';
            ELSE
                IF data='{}' OR data-ARRAY['shipping_option_id','custom_amount','internal_note','description','metadata']<>'{}'
                   OR (data ? 'shipping_option_id' AND jsonb_typeof(data->'shipping_option_id')<>'string')
                   OR (data ? 'custom_amount' AND (data->'custom_amount')::text !~ '^[0-9]{1,9}$')
                THEN RETURN 'invalid'; END IF;
                line := line||data;
                SELECT s.amount INTO price FROM market.shipping_options s WHERE s.tenant=t
                    AND s.id=line->>'shipping_option_id' AND s.currency=currency_code;
                IF NOT FOUND THEN RETURN 'missing'; END IF;
                lines := jsonb_build_array(line||jsonb_build_object('amount',coalesce((line->>'custom_amount')::bigint,price),
                    'action_id',coalesce(line->>'action_id','act_'||gen_random_uuid()::text)));
            END IF;
            work := jsonb_set(work,'{shipping_methods}',lines);
        ELSE
            lines := work->'items';
            fields := ARRAY['quantity','unit_price','metadata','internal_note','compare_at_unit_price'];
            IF op='add_item' THEN
                IF data-'items'<>'{}' OR jsonb_typeof(data->'items') IS DISTINCT FROM 'array' THEN RETURN 'invalid'; END IF;
                IF jsonb_array_length(data->'items')=0 OR jsonb_array_length(lines)+jsonb_array_length(data->'items')>20
                THEN RETURN 'invalid'; END IF;
                fields := fields||ARRAY['variant_id','product_id'];
            ELSE
                SELECT a,n-1 INTO line,pos FROM jsonb_array_elements(lines) WITH ORDINALITY e(a,n)
                WHERE (CASE WHEN op='set_item' THEN coalesce(a->>'id',a->>'product_id') ELSE a->>'action_id' END)=target;
                IF NOT FOUND THEN RETURN 'missing'; END IF;
                IF op='remove_item' THEN
                    SELECT a INTO patch FROM jsonb_array_elements(d.items) a WHERE a->>'product_id'=line->>'product_id';
                    lines := CASE WHEN FOUND THEN jsonb_set(lines,ARRAY[pos::text],patch) ELSE lines-pos END;
                END IF;
            END IF;
            IF op<>'remove_item' THEN
                FOR patch IN SELECT * FROM jsonb_array_elements(CASE WHEN op='add_item' THEN data->'items' ELSE jsonb_build_array(data) END) LOOP
                    IF jsonb_typeof(patch)<>'object' THEN RETURN 'invalid'; END IF;
                    IF patch-fields<>'{}' OR coalesce((patch->'quantity')::text,'') !~ '^[1-9][0-9]?$'
                      OR (patch ? 'unit_price' AND (patch->'unit_price')::text !~ '^[0-9]{1,9}$')
                    THEN RETURN 'invalid'; END IF;
                    IF op='add_item' THEN
                        IF (patch ? 'variant_id')=(patch ? 'product_id') OR
                            jsonb_typeof(coalesce(patch->'variant_id',patch->'product_id'))<>'string' THEN RETURN 'invalid'; END IF;
                        IF patch ? 'variant_id' THEN
                            SELECT v.product_id,v.title,v.unit_price INTO product,title,price FROM market.variants v
                                WHERE v.tenant=t AND v.id=patch->>'variant_id';
                        ELSE
                            SELECT p.id,p.title,p.unit_price INTO product,title,price FROM market.products p
                                WHERE p.tenant=t AND p.id=patch->>'product_id';
                        END IF;
                        IF NOT FOUND THEN RETURN 'missing'; END IF;
                        IF EXISTS (SELECT FROM jsonb_array_elements(lines) a WHERE a->>'product_id'=product) THEN RETURN 'conflict'; END IF;
                        line := jsonb_build_object('id',product,'product_id',product,'title',title,'unit_price',price);
                    END IF;
                    line := line||patch||jsonb_build_object('action_id',coalesce(line->>'action_id','act_'||gen_random_uuid()::text));
                    IF op='add_item' THEN lines := lines||line;
                    ELSE lines := jsonb_set(lines,ARRAY[pos::text],line); END IF;
                END LOOP;
            END IF;
            SELECT sum((a->>'unit_price')::numeric*(a->>'quantity')::integer) INTO amount FROM jsonb_array_elements(lines) a;
            IF amount IS NULL OR amount>9223372036854775807 THEN RETURN 'invalid'; END IF;
            work := work||jsonb_build_object('items',lines,'subtotal',amount);
        END IF;
    END IF;
    UPDATE market.drafts SET pending=work WHERE tenant=t AND id=draft;
    RETURN 'ok';
END $$;

CREATE FUNCTION market.open_draft(t text, draft text, data jsonb, region text, currency_code text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    outcome text;
    customer text;
    info jsonb;
BEGIN
    IF data-ARRAY['customer_id','region_id','currency_code','email','metadata','locale','shipping_address',
                  'billing_address','items','promo_codes','shipping_methods']<>'{}'
       OR jsonb_typeof(data->'region_id') IS DISTINCT FROM 'string'
       OR (data ? 'currency_code' AND data->'currency_code'<>to_jsonb(currency_code))
       OR (data ? 'customer_id' AND jsonb_typeof(data->'customer_id')<>'string')
    THEN RETURN 'invalid'; END IF;
    IF data->>'region_id'<>region THEN RETURN 'missing'; END IF;
    customer := coalesce(data->>'customer_id','guest_'||replace(gen_random_uuid()::text,'-',''));
    INSERT INTO market.drafts(tenant,id,subject,items,subtotal,details)
    VALUES (t,draft,customer,'[]',0,jsonb_build_object('region_id',region,'currency_code',currency_code));
    info := data-ARRAY['region_id','currency_code','items','promo_codes','shipping_methods'];
    IF info<>'{}' THEN
        outcome := market.draft_edit(t,draft,'update','',info,currency_code);
        IF outcome<>'ok' THEN RETURN outcome; END IF;
    END IF;
    PERFORM market.draft_edit(t,draft,'begin','','{}',currency_code);
    IF data ? 'items' AND data->'items'<>'[]' THEN
        outcome := market.draft_edit(t,draft,'add_item','',jsonb_build_object('items',data->'items'),currency_code);
        IF outcome<>'ok' THEN RETURN outcome; END IF;
    END IF;
    IF data ? 'shipping_methods' AND data->'shipping_methods'<>'[]' THEN
        IF jsonb_typeof(data->'shipping_methods')<>'array' THEN RETURN 'invalid'; END IF;
        IF jsonb_array_length(data->'shipping_methods')<>1 THEN RETURN 'invalid'; END IF;
        outcome := market.draft_edit(t,draft,'add_ship','',data->'shipping_methods'->0,currency_code);
        IF outcome<>'ok' THEN RETURN outcome; END IF;
    END IF;
    IF data ? 'promo_codes' AND data->'promo_codes'<>'[]' THEN
        outcome := market.draft_edit(t,draft,'add_promo','',jsonb_build_object('promo_codes',data->'promo_codes'),currency_code);
        IF outcome<>'ok' THEN RETURN outcome; END IF;
    END IF;
    RETURN market.draft_edit(t,draft,'confirm','','{}',currency_code);
END $$;
