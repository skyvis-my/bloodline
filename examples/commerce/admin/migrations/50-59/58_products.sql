ALTER TABLE market.products ADD COLUMN metadata jsonb NOT NULL DEFAULT '{}';
CREATE TABLE market.product_images (
    tenant text NOT NULL, product_id text NOT NULL, id text NOT NULL, url text NOT NULL,
    PRIMARY KEY (tenant,product_id,id),
    FOREIGN KEY (tenant,product_id) REFERENCES market.products(tenant,id) ON DELETE CASCADE
);

CREATE FUNCTION market.catalog_batch(t text, data jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    op text;
    item jsonb;
    pid text;
    img jsonb;
    image_id text;
    image_ids text[];
    seen text[] := '{}';
    result jsonb := '{"created":[],"updated":[],"deleted":[]}';
    row_data jsonb;
    old_price bigint;
    invalid CONSTANT jsonb := '"invalid"';
    missing CONSTANT jsonb := '"missing"';
    conflict CONSTANT jsonb := '"conflict"';
BEGIN
    IF jsonb_typeof(data)<>'object' OR data-ARRAY['create','update','delete']<>'{}' THEN RETURN invalid; END IF;
    FOREACH op IN ARRAY ARRAY['create','update','delete'] LOOP
        IF NOT data ? op THEN CONTINUE; END IF;
        IF jsonb_typeof(data->op)<>'array' THEN RETURN invalid; END IF;
        FOR item IN SELECT * FROM jsonb_array_elements(data->op) LOOP
            IF op='delete' THEN
                IF jsonb_typeof(item)<>'string' THEN RETURN invalid; END IF;
                pid := item#>>'{}';
            ELSE
                IF jsonb_typeof(item)<>'object' THEN RETURN invalid; END IF;
                IF item-ARRAY['id','title','unit_price','stock','metadata','images']<>'{}'
                   OR (item ? 'id' AND jsonb_typeof(item->'id')<>'string')
                   OR (item ? 'title' AND (jsonb_typeof(item->'title')<>'string' OR btrim(item->>'title')='' OR octet_length(item->>'title')>512))
                   OR (item ? 'unit_price' AND (item->'unit_price')::text !~ '^[0-9]{1,9}$')
                   OR (item ? 'stock' AND (item->'stock')::text !~ '^[0-9]{1,9}$')
                   OR (item ? 'metadata' AND jsonb_typeof(item->'metadata')<>'object')
                   OR (item ? 'images' AND jsonb_typeof(item->'images')<>'array') THEN RETURN invalid; END IF;
                pid := item->>'id';
                IF op='create' THEN
                    IF NOT item ? 'title' THEN RETURN invalid; END IF;
                    pid := coalesce(pid,'prod_'||replace(gen_random_uuid()::text,'-',''));
                ELSIF item-'id'='{}' THEN RETURN invalid;
                END IF;
            END IF;
            IF pid IS NULL OR pid !~ '^[a-z0-9_-]{1,64}$' OR pid=ANY(seen) THEN RETURN invalid; END IF;
            seen := array_append(seen,pid);
            IF op='delete' THEN
                IF EXISTS (SELECT FROM market.drafts d WHERE d.tenant=t AND d.status IN ('open','editing','requested')
                    AND (d.items @> jsonb_build_array(jsonb_build_object('product_id',pid))
                    OR d.pending->'items' @> jsonb_build_array(jsonb_build_object('product_id',pid)))) THEN RETURN conflict; END IF;
                DELETE FROM market.products WHERE tenant=t AND id=pid;
                IF NOT FOUND THEN RETURN missing; END IF;
                result:=jsonb_set(result,'{deleted}',result->'deleted'||item);
                CONTINUE;
            ELSIF op='create' THEN
                INSERT INTO market.products(tenant,id,title,unit_price,stock,metadata)
                    VALUES(t,pid,item->>'title',coalesce((item->>'unit_price')::bigint,0),
                        coalesce((item->>'stock')::bigint,0),coalesce(item->'metadata','{}'));
            ELSE
                SELECT unit_price INTO old_price FROM market.products WHERE tenant=t AND id=pid FOR UPDATE;
                IF NOT FOUND THEN RETURN missing; END IF;
                IF old_price<>(item->>'unit_price')::bigint THEN
                    PERFORM c.id FROM market.carts c WHERE c.tenant=t AND NOT completed
                        AND quote IS NOT NULL AND EXISTS (SELECT FROM market.lines l
                            WHERE l.tenant=t AND l.cart_id=c.id AND l.product_id=pid)
                        ORDER BY c.id FOR UPDATE NOWAIT;
                    UPDATE market.carts c SET version=version+1,quote=NULL
                    WHERE c.tenant=t AND NOT completed AND quote IS NOT NULL AND EXISTS
                        (SELECT FROM market.lines l WHERE l.tenant=t AND l.cart_id=c.id AND l.product_id=pid);
                END IF;
                UPDATE market.products SET title=coalesce(item->>'title',title),
                    stock=coalesce((item->>'stock')::bigint,stock),
                    unit_price=coalesce((item->>'unit_price')::bigint,unit_price),
                    metadata=metadata||coalesce(item->'metadata','{}') WHERE tenant=t AND id=pid;
            END IF;
            IF item ? 'images' THEN
                image_ids:='{}';
                FOR img IN SELECT * FROM jsonb_array_elements(item->'images') LOOP
                    IF jsonb_typeof(img)<>'object' THEN RETURN invalid; END IF;
                    IF img-ARRAY['id','url']<>'{}' OR jsonb_typeof(img->'url') IS DISTINCT FROM 'string'
                       OR btrim(img->>'url')='' OR (img ? 'id' AND jsonb_typeof(img->'id')<>'string') THEN RETURN invalid; END IF;
                    image_id:=coalesce(img->>'id','img_'||gen_random_uuid()::text);
                    IF image_id !~ '^[a-zA-Z0-9_-]{1,80}$' OR image_id=ANY(image_ids) THEN RETURN invalid; END IF;
                    image_ids:=array_append(image_ids,image_id);
                    INSERT INTO market.product_images VALUES(t,pid,image_id,img->>'url')
                        ON CONFLICT (tenant,product_id,id) DO UPDATE SET url=excluded.url;
                END LOOP;
                DELETE FROM market.product_images WHERE tenant=t AND product_id=pid AND NOT id=ANY(image_ids);
            END IF;
            SELECT to_jsonb(p)-'tenant' INTO row_data FROM market.products p WHERE tenant=t AND id=pid;
            result:=jsonb_set(result,ARRAY[op||'d'],(result->(op||'d'))||row_data);
        END LOOP;
    END LOOP;
    IF cardinality(seen)=0 THEN RETURN invalid; END IF;
    RETURN result;
EXCEPTION WHEN unique_violation OR foreign_key_violation OR lock_not_available THEN RETURN conflict;
END $$;
