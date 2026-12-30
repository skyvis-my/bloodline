ALTER TABLE market.claims ADD COLUMN actions jsonb NOT NULL DEFAULT '[]';
ALTER TABLE market.exchanges ADD COLUMN actions jsonb NOT NULL DEFAULT '[]';

CREATE FUNCTION market.edit_actions(t text, oid text, prior jsonb, lane text,
                                    verb text, target text, input jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    shipping boolean := lane LIKE '%/shipping-method' OR lane='shipping-method';
    outbound boolean := lane = 'outbound/items';
    batch jsonb;
    candidate jsonb;
    original jsonb;
    pos integer;
    price bigint;
    bought bigint;
    used bigint;
    allowed text[] := ARRAY['internal_note','metadata'];
    invalid CONSTANT jsonb := '"invalid"';
    missing CONSTANT jsonb := '"missing"';
    conflict CONSTANT jsonb := '"conflict"';
BEGIN
    IF jsonb_typeof(input) <> 'object' THEN RETURN invalid; END IF;
    IF verb <> 'add' THEN
        SELECT a, n-1 INTO original,pos FROM jsonb_array_elements(prior) WITH ORDINALITY AS e(a,n)
        WHERE a->>'id'=target AND a->>'type'=lane;
        IF NOT FOUND THEN RETURN missing; END IF;
        IF verb='remove' THEN RETURN prior - pos; END IF;
    END IF;
    IF input='{}' THEN RETURN invalid; END IF;
    IF shipping THEN
        allowed := allowed || ARRAY['custom_amount','description'];
        IF verb='add' THEN allowed := array_append(allowed,'shipping_option_id'); END IF;
    ELSE
        allowed := array_append(allowed,'quantity');
        IF outbound THEN
            allowed := allowed || ARRAY['unit_price','allow_backorder'];
            IF verb='add' THEN allowed := array_append(allowed,'variant_id'); END IF;
        ELSE
            allowed := allowed || ARRAY['reason_id','description'];
            IF lane='claim-items' THEN allowed := array_append(allowed,'reason'); END IF;
            IF verb='add' THEN allowed := array_append(allowed,'id'); END IF;
        END IF;
    END IF;
    IF verb='add' AND NOT shipping THEN
        IF input - 'items' - 'location_id' <> '{}' OR jsonb_typeof(input->'items') IS DISTINCT FROM 'array'
        THEN RETURN invalid; END IF;
        IF input ? 'location_id' THEN
            IF lane <> 'inbound/items' OR jsonb_typeof(input->'location_id') <> 'string' THEN RETURN invalid; END IF;
            IF NOT EXISTS (SELECT FROM market.locations WHERE tenant=t AND id=input->>'location_id')
            THEN RETURN missing; END IF;
        END IF;
        batch := input->'items';
    ELSE
        batch := jsonb_build_array(input);
    END IF;
    IF jsonb_array_length(batch)=0 THEN RETURN invalid; END IF;
    IF verb='add' AND jsonb_array_length(prior)+jsonb_array_length(batch)>100 THEN RETURN conflict; END IF;
    FOR candidate IN SELECT * FROM jsonb_array_elements(batch) LOOP
        IF jsonb_typeof(candidate)<>'object' THEN RETURN invalid; END IF;
        IF candidate - allowed <> '{}' OR EXISTS (
            SELECT FROM jsonb_each(candidate) WHERE
            CASE WHEN key='metadata' THEN jsonb_typeof(value)<>'object'
                 WHEN key='allow_backorder' THEN jsonb_typeof(value)<>'boolean'
                 WHEN key IN ('custom_amount','unit_price','quantity') THEN
                      jsonb_typeof(value)<>'number' OR value::text !~ '^[0-9]{1,9}$'
                 ELSE jsonb_typeof(value)<>'string' OR octet_length(value::text)>1026 END
        ) THEN RETURN invalid; END IF;
        IF verb='add' THEN
            IF NOT shipping AND NOT outbound THEN
                IF NOT candidate ? 'id' THEN RETURN invalid; END IF;
                candidate := (candidate - 'id') || jsonb_build_object('item_id',candidate->'id') || (input - 'items');
            END IF;
            candidate := candidate || jsonb_build_object('id','act_'||replace(gen_random_uuid()::text,'-',''),'type',lane);
        ELSE
            candidate := original || candidate;
        END IF;
        IF shipping THEN
            IF NOT candidate ? 'shipping_option_id' THEN RETURN invalid; END IF;
            SELECT s.amount INTO price FROM market.shipping_options s JOIN market.orders o
                ON o.tenant=s.tenant AND o.currency=s.currency AND o.id=oid
                WHERE s.tenant=t AND s.id=candidate->>'shipping_option_id';
            IF NOT FOUND THEN RETURN missing; END IF;
            candidate := candidate || jsonb_build_object('amount',coalesce((candidate->>'custom_amount')::bigint,price));
        ELSIF coalesce((candidate->>'quantity')::integer,0) NOT BETWEEN 1 AND 99 THEN RETURN invalid;
        ELSIF outbound THEN
            IF NOT candidate ? 'variant_id' THEN RETURN invalid; END IF;
            SELECT unit_price INTO price FROM market.variants WHERE tenant=t AND id=candidate->>'variant_id';
            IF NOT FOUND THEN RETURN missing; END IF;
            IF NOT candidate ? 'unit_price' THEN candidate := candidate || jsonb_build_object('unit_price',price); END IF;
        ELSE
            IF candidate ? 'reason' AND candidate->>'reason' NOT IN ('missing_item','wrong_item','production_failure','other')
            THEN RETURN invalid; END IF;
            IF candidate ? 'reason_id' AND NOT EXISTS (SELECT FROM market.reasons WHERE tenant=t AND deleted_at IS NULL AND id=candidate->>'reason_id')
            THEN RETURN missing; END IF;
            SELECT coalesce(sum((item->>'quantity')::bigint),0) INTO bought FROM market.orders o,
                jsonb_array_elements(o.items) item
                WHERE o.tenant=t AND o.id=oid AND item->>'product_id'=candidate->>'item_id';
            IF bought<=0 THEN RETURN missing; END IF;
            IF lane IN ('receive-items','dismiss-items') THEN
                SELECT coalesce(sum((a->>'quantity')::int),0) INTO bought
                FROM jsonb_array_elements(prior) a
                WHERE a->>'type'='request-items' AND a->>'item_id'=candidate->>'item_id';
            END IF;
            SELECT coalesce(sum((a->>'quantity')::int),0) INTO used FROM jsonb_array_elements(prior) a
            WHERE (a->>'type'=lane OR (lane IN ('receive-items','dismiss-items')
                AND a->>'type' IN ('receive-items','dismiss-items'))) AND a->>'item_id'=candidate->>'item_id' AND a->>'id'<>candidate->>'id';
            IF used+(candidate->>'quantity')::int>bought THEN RETURN conflict; END IF;
        END IF;
        IF verb='add' THEN prior := prior || candidate;
        ELSE prior := jsonb_set(prior,ARRAY[pos::text],candidate); END IF;
    END LOOP;
    RETURN prior;
END $$;
