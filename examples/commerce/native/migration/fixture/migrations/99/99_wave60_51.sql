SET search_path = market, pg_catalog;

-- Medusa v2 writes a draft order from the whole admin creation document, including the
-- sales channel the order belongs to. 57_draft_edits kept only the checkout core, so it
-- refused the rest of the document and a draft created through the admin API could never
-- name its channel. Both functions are replaced here to carry that member in details, to
-- answer with the same codes the checkout core already uses, and to leave no draft behind
-- when one part of the creation document is refused.
--
-- Writing zero units on a pending line is how the admin edit drops it: 57_draft_edits
-- only accepted one to ninety-nine units, so removing a line through
-- /edit/items/item/:id had no answer. A zero on an action or a confirmed line now
-- takes that line out of the edit and prices the rest, and an edit that empties the
-- draft answers with zero instead of refusing to total an empty list. A line with a
-- title and a price but no variant is a custom item: it is priced and kept in the edit,
-- and only an order conversion still needs it to name a product.
--
-- Adding a line is also where the draft meets stock. A variant whose managed components
-- cannot cover the requested units is refused unless the line allows backordering or the
-- variant does, measured per component and per channel location the way the cart lane
-- reserves. A null price is the admin dropping a manual override, so the line falls back
-- to what the catalogue charges and a null custom fee falls back to the shipping option,
-- and a custom item with no price is written at zero. The update lane carries the sales
-- channel as well, and a creation takes the completion status and the notification flag
-- the admin API documents.

CREATE OR REPLACE FUNCTION market.draft_edit(t text, draft text, op text, target text, data jsonb, currency_code text)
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
    needed numeric;
    channel text;
    backorders boolean;
    fields text[];
BEGIN
    SELECT * INTO STRICT d FROM market.drafts WHERE tenant=t AND id=draft;
    channel := nullif(d.details->>'sales_channel_id','');
    IF jsonb_typeof(data)<>'object' THEN RETURN 'invalid'; END IF;
    IF op='update' THEN
        IF data='{}' OR data-ARRAY['email','customer_id','shipping_address','billing_address',
                                   'metadata','locale','sales_channel_id']<>'{}'
           OR EXISTS (SELECT FROM jsonb_each(data) WHERE CASE
               WHEN key IN ('metadata','shipping_address','billing_address') THEN jsonb_typeof(value)<>'object'
               ELSE jsonb_typeof(value)<>'string' OR btrim(value#>>'{}')='' END)
           OR (data ? 'customer_id' AND data->>'customer_id' !~ '^[a-zA-Z0-9_-]{1,64}$')
           OR (data ? 'sales_channel_id' AND data->>'sales_channel_id' !~ '^[a-zA-Z0-9_-]{1,64}$')
        THEN RETURN 'invalid'; END IF;
        IF (data ? 'customer_id' AND NOT EXISTS (SELECT FROM market.customers WHERE tenant=t AND subject=data->>'customer_id'))
           OR (data ? 'sales_channel_id' AND NOT EXISTS (SELECT FROM market.channels WHERE tenant=t AND id=data->>'sales_channel_id'))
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
                   OR (data ? 'custom_amount' AND jsonb_typeof(data->'custom_amount')<>'null'
                             AND (data->'custom_amount')::text !~ '^[0-9]{1,9}$')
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
                fields := fields||ARRAY['variant_id','product_id','title','allow_backorder'];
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
                    IF patch-fields<>'{}' OR (patch->'quantity') IS NULL
                      OR (patch->>'quantity') !~ (CASE WHEN op='add_item' THEN '^[1-9][0-9]?$'
                                                       ELSE '^(0|[1-9][0-9]?)$' END)
                      OR (patch ? 'unit_price' AND jsonb_typeof(patch->'unit_price')<>'null'
                                AND (patch->'unit_price')::text !~ '^[0-9]{1,9}$')
                      OR (patch ? 'allow_backorder' AND jsonb_typeof(patch->'allow_backorder')<>'boolean')
                    THEN RETURN 'invalid'; END IF;
                    IF op='add_item' THEN
                        IF (patch ? 'variant_id') AND (patch ? 'product_id') THEN RETURN 'invalid'; END IF;
                        IF NOT (patch ? 'variant_id') AND NOT (patch ? 'product_id') AND
                           NOT (patch ? 'title') THEN RETURN 'invalid'; END IF;
                        IF patch ? 'variant_id' OR patch ? 'product_id' THEN
                            IF jsonb_typeof(coalesce(patch->'variant_id',patch->'product_id'))<>'string' THEN RETURN 'invalid'; END IF;
                            IF patch ? 'variant_id' THEN
                                SELECT v.product_id,v.title,v.unit_price,v.allow_backorder
                                    INTO product,title,price,backorders FROM market.variants v
                                    WHERE v.tenant=t AND v.id=patch->>'variant_id';
                            ELSE
                                SELECT p.id,p.title,p.unit_price,true INTO product,title,price,backorders
                                    FROM market.products p
                                    WHERE p.tenant=t AND p.id=patch->>'product_id';
                            END IF;
                            IF NOT FOUND THEN RETURN 'missing'; END IF;
                            IF EXISTS (SELECT FROM jsonb_array_elements(lines) a WHERE a->>'product_id'=product) THEN RETURN 'conflict'; END IF;
                            -- A line a managed component cannot cover is only written when the
                            -- admin lets the draft backorder it: the same balance the cart lane
                            -- reserves against, component by component and channel by channel.
                            IF NOT coalesce((patch->>'allow_backorder')::boolean, backorders) AND EXISTS (
                                SELECT FROM (SELECT i.inventory_item_id AS item,
                                        sum((patch->>'quantity')::integer*i.required_quantity) AS want
                                    FROM market.variant_inventory i JOIN market.products p
                                        ON p.tenant=i.tenant AND p.id=product AND p.manage_inventory
                                    WHERE i.tenant=t AND i.variant_id=patch->>'variant_id'
                                    GROUP BY i.inventory_item_id) demand
                                WHERE demand.want>coalesce((SELECT sum(greatest(0,least(s.available,
                                        1000000000-s.reserved))) FROM market.stock_levels s
                                    WHERE s.tenant=t AND s.product=demand.item AND (channel IS NULL OR EXISTS (
                                        SELECT FROM market.location_sales_channels lc WHERE lc.tenant=t
                                        AND lc.location_id=s.location AND lc.channel_id=channel))),0))
                            THEN RETURN 'invalid'; END IF;
                            line := jsonb_build_object('id',product,'product_id',product,'title',title,'unit_price',price);
                        ELSE
                            IF jsonb_typeof(patch->'title')<>'string' OR btrim(patch->>'title')=''
                            THEN RETURN 'invalid'; END IF;
                            line := jsonb_build_object('id','custom_'||gen_random_uuid()::text,'unit_price',0);
                        END IF;
                    END IF;
                    IF op<>'add_item' AND patch->>'quantity'='0' THEN
                        lines := lines - pos;
                    ELSE
                        -- A null price is the admin dropping the manual override, so the line
                        -- goes back to what the catalogue charges for it.
                        IF op<>'add_item' AND jsonb_typeof(patch->'unit_price')='null' THEN
                            price := NULL;
                            IF line ? 'variant_id' THEN
                                SELECT v.unit_price INTO price FROM market.variants v
                                    WHERE v.tenant=t AND v.id=line->>'variant_id';
                            ELSE
                                SELECT p.unit_price INTO price FROM market.products p
                                    WHERE p.tenant=t AND p.id=line->>'product_id';
                            END IF;
                            patch := patch||jsonb_build_object('unit_price',coalesce(price,0));
                        END IF;
                        line := line||patch||jsonb_build_object('action_id',coalesce(line->>'action_id','act_'||gen_random_uuid()::text));
                        IF op='add_item' THEN lines := lines||line;
                        ELSE lines := jsonb_set(lines,ARRAY[pos::text],line); END IF;
                    END IF;
                END LOOP;
            END IF;
            SELECT coalesce(sum((a->>'unit_price')::numeric*(a->>'quantity')::integer),0)
                INTO amount FROM jsonb_array_elements(lines) a;
            IF amount>9223372036854775807 THEN RETURN 'invalid'; END IF;
            work := work||jsonb_build_object('items',lines,'subtotal',amount);
        END IF;
    END IF;
    UPDATE market.drafts SET pending=work WHERE tenant=t AND id=draft;
    RETURN 'ok';
END $$;
CREATE OR REPLACE FUNCTION market.open_draft(t text, draft text, data jsonb, region text, currency_code text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    outcome text;
    customer text;
    info jsonb;
BEGIN
    IF data-ARRAY['customer_id','region_id','currency_code','email','metadata','locale',
                  'shipping_address','billing_address','items','promo_codes','shipping_methods',
                  'sales_channel_id','status','no_notification_order']<>'{}'
       OR jsonb_typeof(data->'region_id') IS DISTINCT FROM 'string'
       OR (data ? 'currency_code' AND data->'currency_code'<>to_jsonb(currency_code))
       OR (data ? 'customer_id' AND jsonb_typeof(data->'customer_id')<>'string')
       OR (data ? 'sales_channel_id' AND jsonb_typeof(data->'sales_channel_id')<>'string')
       OR (data ? 'status' AND data->'status'<>'"completed"'::jsonb)
       OR (data ? 'no_notification_order' AND jsonb_typeof(data->'no_notification_order')<>'boolean')
       OR (data ? 'items' AND jsonb_typeof(data->'items')<>'array')
       OR (data ? 'shipping_methods' AND (jsonb_typeof(data->'shipping_methods')<>'array' OR
                                          jsonb_array_length(data->'shipping_methods')>1))
       OR (data ? 'promo_codes' AND jsonb_typeof(data->'promo_codes')<>'array')
    THEN RETURN 'invalid'; END IF;
    IF data ? 'sales_channel_id' AND NOT EXISTS (SELECT FROM market.channels
       WHERE tenant=t AND id=data->>'sales_channel_id') THEN RETURN 'missing'; END IF;
    IF data->>'region_id'<>region THEN RETURN 'missing'; END IF;
    customer := coalesce(data->>'customer_id','guest_'||replace(gen_random_uuid()::text,'-',''));
    INSERT INTO market.drafts(tenant,id,subject,items,subtotal,details)
    VALUES (t,draft,customer,'[]',0,jsonb_build_object('region_id',region,'currency_code',currency_code)
        || CASE WHEN data ? 'sales_channel_id'
                THEN jsonb_build_object('sales_channel_id',data->'sales_channel_id') ELSE '{}' END
        || CASE WHEN data ? 'no_notification_order'
                THEN jsonb_build_object('no_notification_order',data->'no_notification_order') ELSE '{}' END);
    info := data-ARRAY['region_id','currency_code','items','promo_codes','shipping_methods',
                       'sales_channel_id','status','no_notification_order'];
    -- A create is one unit of work: a rejected part of the document leaves no draft behind.
    IF info<>'{}' THEN
        outcome := market.draft_edit(t,draft,'update','',info,currency_code);
        IF outcome<>'ok' THEN
            DELETE FROM market.drafts WHERE tenant=t AND id=draft;
            RETURN outcome;
        END IF;
    END IF;
    PERFORM market.draft_edit(t,draft,'begin','','{}',currency_code);
    IF data ? 'items' AND data->'items'<>'[]' THEN
        outcome := market.draft_edit(t,draft,'add_item','',jsonb_build_object('items',data->'items'),currency_code);
        IF outcome<>'ok' THEN
            DELETE FROM market.drafts WHERE tenant=t AND id=draft;
            RETURN outcome;
        END IF;
    END IF;
    IF data ? 'shipping_methods' AND data->'shipping_methods'<>'[]' THEN
        outcome := market.draft_edit(t,draft,'add_ship','',data->'shipping_methods'->0,currency_code);
        IF outcome<>'ok' THEN
            DELETE FROM market.drafts WHERE tenant=t AND id=draft;
            RETURN outcome;
        END IF;
    END IF;
    IF data ? 'promo_codes' AND data->'promo_codes'<>'[]' THEN
        outcome := market.draft_edit(t,draft,'add_promo','',jsonb_build_object('promo_codes',data->'promo_codes'),currency_code);
        IF outcome<>'ok' THEN
            DELETE FROM market.drafts WHERE tenant=t AND id=draft;
            RETURN outcome;
        END IF;
    END IF;
    outcome := market.draft_edit(t,draft,'confirm','','{}',currency_code);
    IF outcome<>'ok' THEN
        DELETE FROM market.drafts WHERE tenant=t AND id=draft;
        RETURN outcome;
    END IF;
    RETURN 'ok';
END $$;
