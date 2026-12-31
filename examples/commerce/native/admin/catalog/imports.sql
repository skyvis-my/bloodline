CREATE FUNCTION shop.catalog_import_cells(line text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT array_agg(
        CASE WHEN left(cell.raw, 1) = '"' THEN replace(substr(cell.raw, 2, length(cell.raw) - 2), '""', '"')
             ELSE regexp_replace(cell.raw, '^[[:space:]]+|[[:space:]]+$', '', 'g') END
        ORDER BY cell.position)
    FROM unnest(regexp_match(line,
        '^("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*)$'
    )) WITH ORDINALITY AS cell(raw, position)
$$;

-- A group is one product and its variant rows. Resolve identifiers again at
-- confirmation so a deleted or moved relation cannot bypass tenant checks.
CREATE FUNCTION shop.product_csv_apply(t text, who text, entries jsonb) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
    first_row jsonb := entries->0;
    rid text := nullif(first_row->>'Product Id','');
    parent public.product;
    payload jsonb;
    categories jsonb;
    tags jsonb;
    images jsonb;
    options jsonb;
    choices jsonb;
    variants jsonb := '[]';
    variant jsonb;
    variant_key text;
    source_row jsonb;
    links jsonb;
    definition jsonb;
    option_column text;
    requested text;
    linked text;
    exclusive text;
    old_rank integer;
BEGIN
    SELECT jsonb_agg(value ORDER BY split_part(key,' ',3)::int) INTO categories
    FROM jsonb_each_text(first_row) WHERE key LIKE 'Product Category %' AND value<>'';
    SELECT jsonb_agg(value ORDER BY split_part(key,' ',3)::int) INTO tags
    FROM jsonb_each_text(first_row) WHERE key LIKE 'Product Tag %' AND value<>'';
    SELECT jsonb_agg(jsonb_build_object('url',value) ORDER BY split_part(key,' ',3)::int) INTO images
    FROM jsonb_each_text(first_row) WHERE key LIKE 'Product Image %' AND value<>'';
    SELECT jsonb_agg(jsonb_build_object('title',title,'values',vals) ORDER BY idx) INTO options
    FROM (SELECT split_part(k.key,' ',3)::int idx,k.value title,
        jsonb_agg(DISTINCT r->>replace(k.key,' Name',' Value')) vals
        FROM jsonb_array_elements(entries) r CROSS JOIN LATERAL jsonb_each_text(r) k
        WHERE k.key LIKE 'Variant Option % Name' AND k.value<>'' GROUP BY 1,2) defs;
    payload:=jsonb_strip_nulls(jsonb_build_object('title',first_row->>'Product Title',
        'handle',first_row->>'Product Handle','description',first_row->>'Product Description',
        'status',nullif(first_row->>'Product Status',''),'images',images,
        'shipping_profile_id',nullif(first_row->>'Shipping Profile Id',''),
        'collection_id',nullif(first_row->>'Product Collection Id',''),
        'type_id',nullif(first_row->>'Product Type Id',''),'options',options));
    IF rid IS NOT NULL THEN
        parent:=shop.catalog_variant_parent(t,rid,true);
        IF payload ? 'handle' AND shop.pid(t,payload->>'handle')<>parent.handle THEN PERFORM shop.reject(409); END IF;
        IF payload ?| ARRAY['title','images','status','collection_id','type_id'] THEN
            PERFORM shop.catalog_edit(t,who,rid,payload-ARRAY['handle','description','shipping_profile_id','options']);
        END IF;
        IF payload ? 'description' THEN
            UPDATE public.product SET description=payload->>'description',updated_at=now() WHERE id=parent.id;
        END IF;
        IF payload ? 'shipping_profile_id' AND NOT EXISTS (SELECT FROM public.product_shipping_profile p
            WHERE p.product_id=parent.id AND p.deleted_at IS NULL) THEN
            PERFORM shop.catalog_product_create_links(t,parent.id,jsonb_build_object('shipping_profile_id',payload->'shipping_profile_id'));
        END IF;
    END IF;
    FOR source_row IN SELECT jsonb_array_elements(entries) LOOP
        IF nullif(source_row->>'Variant Title','') IS NULL AND nullif(source_row->>'Variant Id','') IS NULL THEN CONTINUE; END IF;
        SELECT jsonb_object_agg(k.value,source_row->>replace(k.key,' Name',' Value')) INTO choices
        FROM jsonb_each_text(source_row) k WHERE k.key LIKE 'Variant Option % Name' AND k.value<>'';
        variant:=jsonb_strip_nulls(jsonb_build_object('title',source_row->>'Variant Title',
            'sku',nullif(source_row->>'Variant Sku',''),'options',choices,
            'prices',nullif(source_row->'prices','[]'::jsonb)));
        IF rid IS NULL THEN
            variants:=variants || jsonb_build_array(variant);
        ELSE
            variant_key:=nullif(source_row->>'Variant Id','');
            IF variant_key IS NULL OR NOT EXISTS (SELECT FROM public.product_variant v WHERE v.product_id=parent.id
                 AND v.deleted_at IS NULL AND v.metadata->>'external_id'=variant_key) THEN
                IF variant_key IS NOT NULL AND EXISTS (SELECT FROM public.product_variant v JOIN public.product p ON p.id=v.product_id
                    WHERE v.metadata->>'external_id'=variant_key AND p.metadata->>'tenant'=t AND v.deleted_at IS NULL)
                    THEN PERFORM shop.reject(409); END IF;
                SELECT v.metadata->>'external_id' INTO variant_key FROM public.product_variant v WHERE v.product_id=parent.id
                    AND v.deleted_at IS NULL AND v.metadata->'options'=choices;
            END IF;
            IF variant_key IS NULL THEN
                PERFORM shop.catalog_variant_append(t,parent,variant);
            ELSE
                PERFORM shop.catalog_variant_validate(variant,false,false);
                PERFORM shop.catalog_variant_write(t,parent,variant_key,variant,false,false);
            END IF;
        END IF;
    END LOOP;
    IF rid IS NULL THEN
        rid:=shop.catalog_product_create(t,who,'',payload || jsonb_build_object('variants',variants))#>>'{product,id}';
    END IF;
    FOR definition IN SELECT jsonb_array_elements(options) LOOP
        SELECT left(k.key,-5) INTO option_column FROM jsonb_each_text(first_row) k
        WHERE k.key LIKE 'Variant Option % Name' AND k.value=definition->>'title';
        requested:=nullif(first_row->>(option_column || ' Id'),'');
        exclusive:=lower(nullif(first_row->>(option_column || ' Is Exclusive'),''));
        IF exclusive NOT IN ('true','false') THEN PERFORM shop.reject(400); END IF;
        IF requested IS NULL AND exclusive IS DISTINCT FROM 'false' THEN CONTINUE; END IF;
        SELECT d.id,l.rank INTO linked,old_rank FROM public.product_product_option l
        JOIN shop.catalog_option_defs(t) d ON d.internal_id=l.product_option_id
        WHERE l.product_id=shop.pid(t,rid) AND l.deleted_at IS NULL AND d.document->>'title'=definition->>'title';
        IF requested=linked THEN CONTINUE; END IF;
        IF requested IS NULL THEN
            requested:=shop.catalog_option_create(t,definition || '{"is_exclusive":false}'::jsonb);
        END IF;
        -- An exclusive option can only be reused by its current product.
        IF NOT EXISTS (SELECT FROM shop.catalog_option_defs(t) d WHERE d.id=requested
            AND d.document->>'title'=definition->>'title' AND d.document->>'is_exclusive'='false'
            AND NOT EXISTS (SELECT FROM jsonb_array_elements_text(definition->'values') val
                WHERE NOT EXISTS (SELECT FROM public.product_option_value v
                    WHERE v.option_id=d.internal_id AND v.deleted_at IS NULL AND v.value=val)))
            THEN PERFORM shop.reject(400); END IF;
        PERFORM shop.api_optionbatch_products_id_options_batch(t,who,rid,'','',
            jsonb_build_object('add',jsonb_build_array(requested),
              'remove',CASE WHEN linked IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(linked) END,
              'ranks',jsonb_build_object(definition->>'title',coalesce(old_rank,0))));
    END LOOP;
    IF categories IS NOT NULL OR tags IS NOT NULL THEN
        links:=shop.api_get_products_one_taxonomy(t,who,rid,'','','{}')->'catalog_links';
        PERFORM shop.api_post_products_one_taxonomy(t,who,rid,'','',jsonb_build_object(
            'categories',coalesce(categories,jsonb_path_query_array(links,'$.categories[*].id')),
            'tags',coalesce(tags,jsonb_path_query_array(links,'$.tags[*].id')),
            'types',jsonb_path_query_array(links,'$.types[*].id'),
            'collections',jsonb_path_query_array(links,'$.collections[*].id')));
    END IF;
    RETURN rid;
END $$;

GRANT UPDATE (description) ON public.product TO shop;

-- Split records only outside quoted cells. A malformed quote must never shift
-- later values into a different price or product column.
CREATE FUNCTION shop.product_csv_rows(content text) RETURNS SETOF jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE
    headings text[];
    cells text[] := '{}';
    ch text;
    cell text := '';
    quoted boolean := false;
    closed boolean := false;
    separator text;
    n integer := 0;
    invalid text;
BEGIN
    IF content IS NULL OR octet_length(content)>65536 THEN PERFORM shop.reject(400); END IF;
    content := replace(ltrim(content,chr(65279)),E'\r\n',E'\n') || E'\n';
    separator := CASE WHEN strpos(split_part(content,E'\n',1),';')>0 THEN ';' ELSE ',' END;
    FOREACH ch IN ARRAY string_to_array(content,NULL) LOOP
        IF quoted THEN
            IF ch='"' THEN quoted:=false; closed:=true;
            ELSE cell:=cell||ch; END IF;
        ELSIF ch='"' AND (closed OR cell='') THEN
            IF closed THEN cell:=cell||'"'; END IF;
            quoted:=true;
            closed:=false;
        ELSIF ch=separator OR ch=E'\n' THEN
            IF ch=E'\n' AND cardinality(cells)=0 AND cell='' AND NOT closed THEN CONTINUE; END IF;
            cells:=array_append(cells,cell);
            IF cardinality(cells)>256 THEN PERFORM shop.reject(400); END IF;
            cell:='';
            closed:=false;
            IF ch=separator THEN CONTINUE; END IF;
            IF headings IS NULL THEN
                headings:=cells;
                IF cardinality(headings)<>(SELECT count(DISTINCT h) FROM unnest(headings) h)
                    THEN PERFORM shop.reject(400); END IF;
                SELECT string_agg(h,'", "' ORDER BY pos) INTO invalid FROM unnest(headings) WITH ORDINALITY c(h,pos)
                WHERE h !~ '^(Shipping Profile Id|Product (Id|Handle|Title|Subtitle|Status|Description|Thumbnail|External Id|Type Id|Collection Id|Discountable|(Tag|Image|Category) [1-9][0-9]*)|Variant (Id|Title|Sku|Barcode|Ean|Upc|Manage Inventory|Allow Backorder|Metadata|Variant Rank|Thumbnail|Image [1-9][0-9]*|Option [1-9][0-9]* (Name|Value|Id|Is Exclusive)|Price (.+ \[)?[A-Za-z]{3}\]?)|(Product|Variant) (Weight|Height|Length|Width|Hs Code|Mid Code|Origin Country|Material))$';
                IF invalid IS NOT NULL THEN
                    RAISE EXCEPTION 'Invalid column name(s) "%"',left(invalid,512) USING ERRCODE='BC438';
                END IF;
            ELSE
                n:=n+1;
                IF n>200 OR cardinality(cells)<>cardinality(headings) THEN PERFORM shop.reject(400); END IF;
                RETURN NEXT jsonb_object(headings,cells);
            END IF;
            cells:='{}';
        ELSIF closed OR ch='"' THEN PERFORM shop.reject(400);
        ELSE cell:=cell||ch;
        END IF;
    END LOOP;
    IF quoted OR n=0 THEN PERFORM shop.reject(400); END IF;
END $$;

CREATE FUNCTION shop.product_csv_prices(t text, row_data jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE
    column_name text;
    amount text;
    region_name text;
    region_key text;
    currency text;
    prices jsonb := '[]';
BEGIN
    FOR column_name,amount IN SELECT key,value FROM jsonb_each_text(row_data)
        WHERE starts_with(key,'Variant Price ') AND value<>'' ORDER BY length(key),key LOOP
        IF amount !~ '^[0-9]{1,9}$' THEN PERFORM shop.reject(400); END IF;
        region_name:=lower(substring(column_name FROM '^Variant Price (.+) \[[a-zA-Z]{3}\]$'));
        currency:=lower(substring(column_name FROM '([a-zA-Z]{3})\]?$'));
        region_key:=NULL;
        IF region_name IS NOT NULL THEN
            SELECT coalesce(r.metadata->>'external_id',r.id) INTO region_key FROM public.region r
            WHERE r.metadata->>'tenant'=t AND r.deleted_at IS NULL AND lower(r.name)=region_name
              AND lower(r.currency_code)=currency ORDER BY r.id LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Region with name "%" not found, used by "%"',left(region_name,128),left(lower(column_name),180)
                    USING ERRCODE='BC438';
            END IF;
        END IF;
        prices:=prices || (jsonb_build_object('amount',amount::integer,'currency_code',currency)
            || CASE WHEN region_key IS NULL THEN '{}'::jsonb
                    ELSE jsonb_build_object('rules',jsonb_build_object('region_id',region_key)) END);
    END LOOP;
    RETURN prices;
END $$;

CREATE FUNCTION shop.product_csv_stage(t text, who text, content text, context_doc jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    row_data jsonb;
    grouped jsonb := '{}';
    key text;
    rid text;
    job_id text := shop.uid('imp_');
    creates integer:=0;
    updates integer:=0;
BEGIN
    FOR row_data IN SELECT * FROM shop.product_csv_rows(content) LOOP
        rid:=nullif(row_data->>'Product Id','');
        IF rid IS NOT NULL AND NOT EXISTS (SELECT FROM public.product p WHERE p.id=shop.pid(t,rid)
            AND p.metadata->>'tenant'=t AND p.deleted_at IS NULL) THEN PERFORM shop.reject(404); END IF;
        key:=coalesce(rid,nullif(row_data->>'Product Handle',''));
        IF key IS NULL OR key !~ '^[a-zA-Z0-9_-]{1,128}$' THEN PERFORM shop.reject(400); END IF;
        key:=CASE WHEN rid IS NULL THEN 'create:' ELSE 'update:' END || key;
        IF NOT grouped ? key THEN
            IF rid IS NULL THEN creates:=creates+1; ELSE updates:=updates+1; END IF;
        END IF;
        grouped:=jsonb_set(grouped,ARRAY[key],coalesce(grouped->key,'[]') ||
            jsonb_build_array(row_data || jsonb_build_object('prices',shop.product_csv_prices(t,row_data))));
    END LOOP;
    INSERT INTO public.workflow_execution(id,workflow_id,transaction_id,execution,context,state)
    VALUES(job_id,'bloodline.catalog.product-import',job_id,
        jsonb_build_object('sheet',grouped,'total',creates+updates),
        context_doc || jsonb_build_object('tenant',t,'subject',who),'waiting');
    RETURN jsonb_build_object('transaction_id',job_id,'summary',jsonb_build_object('toCreate',creates,'toUpdate',updates));
END $$;

CREATE FUNCTION shop.catalog_import_stage(t text, who text, body jsonb, import_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    artifact jsonb;
    filename text := regexp_replace(body->>'originalname', '^[[:space:]]+|[[:space:]]+$', '', 'g');
    lines text[];
    header text[];
    line text;
    cells text[];
    product_key text;
    product_title text;
    unit_price text;
    stock text;
    reason text;
    accepted jsonb := '[]';
    updates jsonb := '[]';
    invalid jsonb := '[]';
    existing text[] := ARRAY[]::text[];
    seen text[] := ARRAY[]::text[];
    physical_key text;
    row_body jsonb;
    records integer := 0;
    chunks integer;
    import_key text := shop.uid('imp_');
BEGIN
    IF import_mode='whole' AND body ? 'csv' THEN
        IF body-ARRAY['filename','csv'] <> '{}' OR jsonb_typeof(body->'csv') IS DISTINCT FROM 'string'
           OR jsonb_typeof(body->'filename') IS DISTINCT FROM 'string'
           OR NOT shop.upload_valid_name(body->>'filename') OR right(body->>'filename',4)<>'.csv'
           OR NOT shop.upload_valid_content(body->>'csv') THEN PERFORM shop.reject(400); END IF;
        RETURN shop.product_csv_stage(t,who,body->>'csv',jsonb_build_object(
            'mode',import_mode,'filename',body->>'filename'));
    END IF;
    IF body->>'extension'='.csv' AND body->>'size'='0' AND NOT shop.upload_valid_id(body->>'file_key') THEN
        RAISE EXCEPTION 'An unknown error occurred.' USING ERRCODE='BC438';
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['file_key', 'originalname', 'extension', 'size', 'mime_type'] <> '{}'
       OR jsonb_typeof(body->'file_key') IS DISTINCT FROM 'string'
       OR body->>'file_key' COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR body->>'file_key' IN ('-', '_')
       OR jsonb_typeof(body->'originalname') IS DISTINCT FROM 'string'
       OR octet_length(filename) NOT BETWEEN 1 AND 256
       OR filename ~ '[[:cntrl:]/]' OR strpos(filename, chr(92)) > 0
       OR right(filename, 4) <> '.csv'
       OR coalesce(body->>'extension','') NOT IN ('csv','.csv')
       OR body->>'mime_type' IS DISTINCT FROM 'text/csv'
       OR jsonb_typeof(body->'size') IS DISTINCT FROM 'number'
       OR body->>'size' !~ '^[0-9]{1,5}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF (body->>'size')::integer > 65536 THEN PERFORM shop.reject(400); END IF;

    artifact := shop.api_get_uploads_one(t, who, body->>'file_key', '', '', '{}')->'artifact';
    IF artifact->>'name' IS DISTINCT FROM filename
       OR artifact->>'media_type' IS DISTINCT FROM 'text/csv'
       OR artifact->'size' IS DISTINCT FROM body->'size'
       OR octet_length(artifact->>'content') IS DISTINCT FROM (body->>'size')::integer THEN
        PERFORM shop.reject(400);
    END IF;

    IF (artifact->>'content') ~ '^"?(Product |Variant |Shipping Profile Id)' THEN
        RETURN shop.product_csv_stage(t,who,artifact->>'content',jsonb_build_object(
            'mode',import_mode,'artifact_id',body->>'file_key','filename',filename));
    END IF;
    lines := string_to_array(replace(artifact->>'content', E'\r\n', E'\n'), E'\n');
    header := shop.catalog_import_cells(lines[1]);
    IF header IS NULL OR NOT header @> ARRAY['id', 'title', 'unit_price', 'stock'] THEN
        PERFORM shop.reject(400);
    END IF;

    FOREACH line IN ARRAY lines[2:] LOOP
        IF line = '' THEN CONTINUE; END IF;
        records := records + 1;
        IF records > 200 THEN PERFORM shop.reject(400); END IF;
        cells := shop.catalog_import_cells(line);
        product_key := cells[array_position(header, 'id')];
        product_title := cells[array_position(header, 'title')];
        unit_price := regexp_replace(cells[array_position(header, 'unit_price')], '^0+(?=[0-9])', '');
        stock := regexp_replace(cells[array_position(header, 'stock')], '^0+(?=[0-9])', '');
        reason := CASE
            WHEN cells IS NULL
                 AND line !~ '^(?:"(?:[^"]|"")*"|[^",]*)(?:,(?:"(?:[^"]|"")*"|[^",]*))*$' THEN 'quote'
            WHEN cells IS NULL THEN 'columns'
            WHEN product_key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN 'id'
            WHEN product_title !~ '[^[:space:]]' OR octet_length(product_title) > 512 THEN 'title'
            WHEN unit_price !~ '^[0-9]{1,9}$' THEN 'unit_price'
            WHEN unit_price::integer > 100000000 THEN 'unit_price'
            WHEN stock !~ '^[0-9]{1,7}$' THEN 'stock'
            WHEN stock::integer > 1000000 THEN 'stock'
            WHEN product_key = ANY(seen) THEN 'duplicate'
        END;
        IF reason IS NOT NULL THEN
            IF import_mode = 'whole' THEN PERFORM shop.reject(400); END IF;
            IF jsonb_array_length(invalid) < 20 THEN
                invalid := invalid || jsonb_build_object('row', records + 1, 'reason', reason);
            END IF;
            CONTINUE;
        END IF;

        seen := array_append(seen, product_key);
        physical_key := shop.pid(t, product_key);
        row_body := jsonb_build_object('id', product_key, 'title', product_title,
            'unit_price', unit_price::integer, 'stock', stock::integer);
        IF EXISTS (SELECT FROM public.product p WHERE p.id = physical_key
               AND p.deleted_at IS NULL AND p.metadata->>'tenant' = t
               AND p.metadata->>'external_id' = product_key) THEN
            -- A live row owned by this tenant is an update, not a lost collision.
            updates := updates || row_body;
            existing := array_append(existing, product_key);
        ELSIF EXISTS (SELECT FROM public.product p WHERE p.id = physical_key) THEN
            -- A deleted or foreign row still owns the key: it can be neither created nor
            -- updated from this tenant, so it stays out of both lanes.
            existing := array_append(existing, product_key);
        ELSE
            accepted := accepted || row_body;
        END IF;
    END LOOP;
    IF records = 0 THEN PERFORM shop.reject(400); END IF;

    chunks := (records + 49) / 50;
    INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, execution, context, state)
    VALUES (import_key, 'bloodline.catalog.product-import', import_key,
        jsonb_build_object('rows', accepted, 'updates', updates, 'total', records),
        jsonb_build_object('tenant', t, 'subject', who, 'mode', import_mode,
            'artifact_id', body->>'file_key', 'filename', filename), 'waiting');

    RETURN jsonb_build_object('transaction_id', import_key, 'summary', jsonb_build_object(
        'total', records, 'validated', jsonb_array_length(accepted) + jsonb_array_length(updates),
        'rejected', records - jsonb_array_length(accepted) - jsonb_array_length(updates),
        'to_create', jsonb_array_length(accepted), 'to_update', jsonb_array_length(updates),
        'chunks', chunks, 'invalid', invalid,
        'existing', ARRAY(SELECT key FROM unnest(existing) AS keys(key) ORDER BY key COLLATE "C" LIMIT 20)));
END;
$$;

CREATE FUNCTION shop.catalog_import_confirm(t text, who text, rid text, body jsonb, import_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    job public.workflow_execution;
    product jsonb;
    products text[] := ARRAY[]::text[];
    revised text[] := ARRAY[]::text[];
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    SELECT w.* INTO job
    FROM public.workflow_execution w
    WHERE w.workflow_id = 'bloodline.catalog.product-import'
      AND w.transaction_id = rid AND w.id = rid AND w.deleted_at IS NULL
      AND w.context->>'tenant' = t AND w.context->>'mode' = import_mode
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF job.state <> 'waiting' THEN PERFORM shop.reject(409); END IF;
    IF job.execution ? 'sheet' THEN
        FOR product IN SELECT value FROM jsonb_each(job.execution->'sheet') ORDER BY key LOOP
            IF nullif(product#>>'{0,Product Id}','') IS NULL THEN
                products:=array_append(products,shop.product_csv_apply(t,who,product));
            ELSE
                revised:=array_append(revised,shop.product_csv_apply(t,who,product));
            END IF;
        END LOOP;
    ELSIF jsonb_array_length(coalesce(job.execution->'rows','[]'::jsonb))
       + jsonb_array_length(coalesce(job.execution->'updates','[]'::jsonb)) = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- A conflict from publish aborts the whole request, including earlier rows.
    FOR product IN
        SELECT value FROM jsonb_array_elements(coalesce(job.execution->'rows','[]'::jsonb))
        ORDER BY value->>'id' COLLATE "C"
    LOOP
        PERFORM shop.publish(t, who, '', product);
        products := array_append(products, product->>'id');
    END LOOP;
    -- A staged row that names this tenant's own product takes the batch update lane, so a
    -- corrected upload changes the product instead of being reported and then dropped.
    FOR product IN
        SELECT value FROM jsonb_array_elements(coalesce(job.execution->'updates','[]'::jsonb))
        ORDER BY value->>'id' COLLATE "C"
    LOOP
        PERFORM shop.api_catalog_batch(t, who, '', '', '', jsonb_build_object('update',
            jsonb_build_array(product)));
        revised := array_append(revised, product->>'id');
    END LOOP;

    UPDATE public.workflow_execution
    SET state = 'done', updated_at = now(), execution = jsonb_build_object(
        'products', products, 'revised', revised, 'total', job.execution->'total')
    WHERE (workflow_id, transaction_id, run_id) = (job.workflow_id, job.transaction_id, job.run_id);

    INSERT INTO public.notification (id, "to", channel, template, data, resource_id, resource_type, status)
    VALUES (shop.uid('notif_'), who, 'feed', 'admin-ui', jsonb_build_object(
        'title','Product import', 'transaction_id',rid,
        'description',format('Product import of file %s completed successfully!', job.context->>'filename')),
        t,'shop.admin.notification','success');

    RETURN jsonb_build_object('transaction_id', rid, 'mode', import_mode, 'status', 'confirmed',
        'inserted', cardinality(products), 'updated', cardinality(revised),
        'total', job.execution->'total', 'products', products || revised);
END;
$$;

CREATE FUNCTION shop.api_productimport_stage(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_stage(t, who, body, 'chunks')
$$;

CREATE FUNCTION shop.api_productimport_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_confirm(t, who, rid, body, 'chunks')
$$;

CREATE FUNCTION shop.api_productimport_legacy_stage(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_stage(t, who, body, 'whole')
$$;

CREATE FUNCTION shop.api_productimport_legacy_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_import_confirm(t, who, rid, body, 'whole')
$$;

CREATE FUNCTION shop.catalog_export_csv(cells text[]) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT string_agg('"' || replace(regexp_replace(coalesce(cell.value, ''), '[[:cntrl:]]', '', 'g'),
        '"', '""') || '"', ',' ORDER BY cell.position)
    FROM unnest(cells) WITH ORDINALITY AS cell(value, position)
$$;
-- Fetch successive Admin pages under the same statement snapshot.
CREATE FUNCTION shop.product_export_pages(t text, filters jsonb, categories boolean, page_size integer)
RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
    selection jsonb;
    page_offset integer := 0;
BEGIN
    IF filters ?| ARRAY['fields','limit','offset'] OR page_size NOT BETWEEN 1 AND 1000 THEN
        PERFORM shop.reject(400);
    END IF;
    LOOP
        selection := shop.api_get_products(t,'','','','',filters || jsonb_build_object(
            'limit',least(page_size,200)::text,'offset',page_offset::text,
            'fields',CASE WHEN categories THEN '*categories,-variants' ELSE '-variants' END));
        IF (selection->>'count')::integer > 1000 THEN PERFORM shop.reject(409); END IF;
        RETURN QUERY SELECT jsonb_array_elements(selection->'products');
        page_offset := page_offset + least(page_size,200);
        EXIT WHEN page_offset >= (selection->>'count')::integer;
    END LOOP;
END $$;

-- One header spans the entire result, including columns first seen on later variants.
CREATE FUNCTION shop.product_sheet(t text, filters jsonb, categories boolean, page_size integer)
RETURNS TABLE(headers text[], records integer, csv text)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
    product jsonb;
    variant jsonb;
    stored public.product_variant;
    data jsonb;
    item jsonb;
    attribute text;
    label text;
    position_index integer;
    rows_json jsonb := '[]';
    product_fields text[] := ARRAY['id','title','handle','description','subtitle','status','external_id',
        'discountable','is_giftcard','collection_id','type_id','thumbnail','height','width','length','weight',
        'hs_code','mid_code','material','origin_country','created_at','updated_at','deleted_at'];
    variant_fields text[] := ARRAY['id','title','sku','product_id','variant_rank','allow_backorder',
        'manage_inventory','barcode','ean','upc','thumbnail','height','width','length','weight','hs_code',
        'mid_code','material','origin_country','metadata','created_at','updated_at','deleted_at'];
BEGIN
    headers := ARRAY(SELECT 'Product ' || initcap(replace(k,'_',' ')) FROM unnest(product_fields) k)
        || ARRAY(SELECT 'Variant ' || initcap(replace(k,'_',' ')) FROM unnest(variant_fields) k);
    records := 0;
    FOR product IN SELECT * FROM shop.product_export_pages(t,filters,categories,page_size) LOOP
        -- Keep products without variants in the sheet.
        FOR stored IN SELECT v.* FROM (SELECT 1) anchor LEFT JOIN public.product_variant v
            ON v.product_id=shop.pid(t,product->>'id') AND v.deleted_at IS NULL
            ORDER BY v.variant_rank,v.created_at,v.metadata->'input_position',v.id LOOP
            data := '{}';
            FOREACH attribute IN ARRAY product_fields LOOP
                data := data || jsonb_build_object('Product ' || initcap(replace(attribute,'_',' ')),product->attribute);
            END LOOP;
            FOR item,position_index IN SELECT value,ordinality FROM jsonb_array_elements(product->'images') WITH ORDINALITY LOOP
                data := data || jsonb_build_object('Product Image ' || position_index,item->'url');
            END LOOP;
            FOR item,position_index IN SELECT value,ordinality FROM jsonb_array_elements(product->'tags') WITH ORDINALITY LOOP
                data := data || jsonb_build_object('Product Tag ' || position_index,item->'value');
            END LOOP;
            IF categories THEN
                FOR item,position_index IN SELECT value,ordinality FROM jsonb_array_elements(product->'categories') WITH ORDINALITY LOOP
                    data := data || jsonb_build_object('Product Category ' || position_index,item->'id');
                END LOOP;
            END IF;
            IF stored.id IS NOT NULL THEN
                variant := to_jsonb(stored) || shop.catalog_variant_document(stored,product->>'id');
                variant := variant || jsonb_build_object('metadata',stored.metadata->'properties',
                    'sku',nullif(variant->>'sku',variant->>'id'));
                FOREACH attribute IN ARRAY variant_fields LOOP
                    data := data || jsonb_build_object('Variant ' || initcap(replace(attribute,'_',' ')),variant->attribute);
                END LOOP;
                FOR item,position_index IN SELECT value,ordinality FROM jsonb_array_elements(shop.catalog_variant_images(stored)) WITH ORDINALITY LOOP
                    data := data || jsonb_build_object('Variant Image ' || position_index,item->'url');
                END LOOP;
                FOR item,position_index IN SELECT value,ordinality FROM jsonb_array_elements(product->'options') WITH ORDINALITY LOOP
                    label := 'Variant Option ' || position_index;
                    data := data || jsonb_build_object(label || ' Id',item->'id',label || ' Name',item->'title',
                        label || ' Value',variant->'options'->(item->>'title'));
                END LOOP;
                FOR item IN SELECT jsonb_array_elements(variant->'prices') LOOP
                    label := upper(item->>'currency_code');
                    IF item#>>'{rules,region_id}' IS NOT NULL THEN
                        SELECT initcap(r.name) || ' [' || label || ']' INTO label FROM public.region r
                        WHERE r.deleted_at IS NULL AND coalesce(r.metadata->>'external_id',r.id)=item#>>'{rules,region_id}'
                            AND (r.metadata->>'tenant'=t OR (r.id='reg_us' AND r.metadata->>'tenant' IS NULL));
                        IF NOT FOUND THEN CONTINUE; END IF;
                    END IF;
                    data := data || jsonb_build_object('Variant Price ' || label,item->'amount');
                END LOOP;
            END IF;
            rows_json := rows_json || jsonb_build_array(data);
            records := records+1;
            IF records > 1000 OR pg_column_size(rows_json)>1048576 THEN PERFORM shop.reject(409); END IF;
        END LOOP;
    END LOOP;
    headers := headers || ARRAY(SELECT DISTINCT k FROM jsonb_array_elements(rows_json) r,
        LATERAL jsonb_object_keys(r) k WHERE NOT k=ANY(headers) ORDER BY k);
    SELECT shop.catalog_export_csv(headers) || coalesce(E'\n' || string_agg((
        SELECT string_agg('"' || replace(coalesce(r.doc->>h.name,''),'"','""') || '"',',' ORDER BY h.pos)
        FROM unnest(headers) WITH ORDINALITY h(name,pos)),E'\n' ORDER BY r.pos),'')
    INTO csv FROM jsonb_array_elements(rows_json) WITH ORDINALITY r(doc,pos);
    RETURN NEXT;
END $$;


CREATE FUNCTION shop.catalog_export(t text, who text, body jsonb, resource text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    allowed_fields text[] := CASE resource WHEN 'products' THEN ARRAY['id', 'title', 'unit_price', 'stock', 'metadata']
        ELSE ARRAY['id', 'title', 'stock', 'available', 'reserved', 'on_hand', 'levels'] END;
    columns text[] := allowed_fields;
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}');
    query_fields text[];
    filters jsonb := coalesce(body->'filter', '{}');
    export_format text := coalesce(body->>'format', 'csv');
    page_size integer := 200;
    row_count integer;
    content text;
    export_key text := shop.uid('exp_');
    media text := CASE export_format WHEN 'csv' THEN 'text/csv' ELSE 'application/json' END;
    details jsonb;
    created_epoch bigint;
    sheet boolean := resource = 'inventory' AND export_format = 'csv'
        AND NOT body ? 'fields' AND NOT query ? 'fields';
    product_csv boolean := resource = 'products' AND export_format = 'csv'
        AND NOT body ? 'fields' AND (NOT query ? 'fields' OR query->>'fields' = '*categories');
    include_categories boolean := query->>'fields' = '*categories';
    filename text := resource || '.' || export_format;
    notice text;
    notice_title text := CASE WHEN sheet THEN 'Inventory export' ELSE 'Product export' END;
BEGIN
    IF sheet THEN
        IF EXISTS (SELECT FROM jsonb_each(query) q WHERE filters ? q.key AND filters->q.key <> q.value)
            THEN PERFORM shop.reject(400); END IF;
        filters := filters || query;
        query := '{}';
        filename := export_key || '-inventory-item-exports.csv';
    ELSIF resource = 'products' AND export_format = 'csv' THEN
        filename := export_key || '-product-exports.csv';
        IF product_csv THEN
            IF EXISTS (SELECT FROM jsonb_each(query) q WHERE filters ? q.key AND filters->q.key <> q.value)
                THEN PERFORM shop.reject(400); END IF;
            filters := filters || (query-'fields');
            query := '{}';
        END IF;
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['fields', 'filter', 'batch_size', 'format'] <> '{}'
       OR export_format NOT IN ('csv', 'json')
       OR (body ? 'format' AND jsonb_typeof(body->'format') <> 'string')
       OR jsonb_typeof(filters) <> 'object'
       OR (NOT product_csv AND filters - (CASE WHEN sheet THEN ARRAY['id','title','location_levels[location_id]'] ELSE ARRAY['id','title'] END) <> '{}')
       OR jsonb_typeof(query) <> 'object' OR query - 'fields' <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF NOT product_csv AND EXISTS (SELECT FROM jsonb_each(filters) AS f(key, value)
        WHERE jsonb_typeof(f.value) <> 'string'
           OR octet_length(f.value #>> '{}') NOT BETWEEN 1 AND 64
           OR (f.value #>> '{}') ~ '[[:cntrl:]"]' OR strpos(f.value #>> '{}', chr(92)) > 0) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'batch_size' THEN
        IF jsonb_typeof(body->'batch_size') <> 'number' OR body->>'batch_size' !~ '^[0-9]{1,4}$' THEN
            PERFORM shop.reject(400);
        END IF;
        page_size := (body->>'batch_size')::integer;
        IF page_size NOT BETWEEN 1 AND 1000 THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF query ? 'fields' THEN
        IF jsonb_typeof(query->'fields') <> 'string' OR octet_length(query->>'fields') > 1024 THEN
            PERFORM shop.reject(400);
        END IF;
        query_fields := string_to_array(query->>'fields', ',');
        columns := query_fields;
    END IF;
    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'fields') > cardinality(allowed_fields) THEN PERFORM shop.reject(400); END IF;
        SELECT array_agg(entry.value #>> '{}' ORDER BY entry.position) INTO columns
        FROM jsonb_array_elements(body->'fields') WITH ORDINALITY AS entry(value, position);
        IF query_fields IS NOT NULL AND columns IS DISTINCT FROM query_fields THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF columns IS NULL OR cardinality(columns) NOT BETWEEN 1 AND cardinality(allowed_fields)
       OR NOT columns <@ allowed_fields
       OR cardinality(columns) <> (SELECT count(DISTINCT name) FROM unnest(columns) AS fields(name)) THEN
        PERFORM shop.reject(400);
    END IF;

    IF sheet THEN
        SELECT headers, records, csv INTO columns, row_count, content FROM shop.inventory_sheet(t, filters, page_size);
    ELSIF product_csv THEN
        SELECT headers, records, csv INTO columns, row_count, content FROM shop.product_sheet(t,filters,include_categories,page_size);
    ELSE
    WITH inventory AS MATERIALIZED (
        SELECT owned.external_id AS id, owned.physical_id, i.title
        FROM shop.catalog_inventory_items(t, filters->>'id') owned
        JOIN public.inventory_item i ON i.id = owned.physical_id
        WHERE resource = 'inventory' AND (NOT filters ? 'title' OR i.title = filters->>'title')
        ORDER BY owned.external_id COLLATE "C" LIMIT page_size + 1
    ), products AS MATERIALIZED (
        SELECT p.* FROM shop.product_rows(t, false, filters->>'id') p
        WHERE resource = 'products' AND (NOT filters ? 'title' OR p.title = filters->>'title')
        ORDER BY p.id COLLATE "C" LIMIT page_size + 1
    ), documents AS (
        SELECT p.id, to_jsonb(p) - 'internal_id' AS document FROM products p
        UNION ALL
        SELECT i.id, jsonb_build_object('id', i.id, 'title', i.title, 'stock', totals.stock,
            'available', totals.on_hand - totals.reserved, 'reserved', totals.reserved,
            'on_hand', totals.on_hand, 'levels', totals.level_count)
        FROM inventory i
        CROSS JOIN LATERAL (
            SELECT coalesce(max(l.stocked_quantity) FILTER (WHERE l.id = 'ilevel_' || substr(i.physical_id, 7)),
                       sum(l.stocked_quantity), 0) AS stock,
                   coalesce(sum(l.reserved_quantity), 0) AS reserved,
                   coalesce(sum(l.stocked_quantity), 0) AS on_hand, count(*) AS level_count
            FROM public.inventory_level l
            JOIN public.stock_location s ON s.id = l.location_id AND s.deleted_at IS NULL
            WHERE l.inventory_item_id = i.physical_id AND l.deleted_at IS NULL
              AND (s.id = 'loc_' || t OR s.metadata->>'tenant' = t)
        ) totals
    )
    SELECT count(*), CASE export_format WHEN 'csv' THEN shop.catalog_export_csv(columns)
        || coalesce(E'\n' || string_agg(shop.catalog_export_csv(ARRAY(
            SELECT d.document->>f.name FROM unnest(columns)
                WITH ORDINALITY AS f(name, position) ORDER BY f.position)), E'\n' ORDER BY d.id COLLATE "C"), '')
        ELSE coalesce(jsonb_agg((
            SELECT jsonb_object_agg(f.name, d.document->f.name) FROM unnest(columns) AS f(name)
        ) ORDER BY d.id COLLATE "C"), '[]'::jsonb)::text END
    INTO row_count, content
    FROM documents d;
    END IF;

    IF (NOT product_csv AND row_count > page_size) OR octet_length(content) > 65536 THEN PERFORM shop.reject(409); END IF;

    PERFORM shop.api_post_uploads(t, who, '', '', '', jsonb_build_object(
        'id', export_key, 'name', filename, 'media_type', media, 'content', content));
    details := jsonb_build_object('id', export_key, 'resource', resource, 'subject', who,
        'format', export_format, 'fields', columns, 'filter', filters, 'batch_size', page_size,
        'row_count', row_count, 'bytes', octet_length(content), 'artifact_id', export_key);
    IF sheet OR (resource = 'products' AND export_format = 'csv') THEN
        notice := shop.uid('notif_');
        INSERT INTO public.notification (id, "to", channel, template, data, resource_id, resource_type, status)
        VALUES (notice, who, 'feed', 'admin-ui', jsonb_build_object('title',notice_title,
            'message',notice_title || ' completed successfully!', 'description',notice_title || ' completed successfully!',
            'transaction_id',export_key,'file',jsonb_build_object('url','/admin/uploads/' || filename,
                'filename',filename,'mimeType','text/csv')), t,'shop.admin.notification','success');
        details := details || jsonb_build_object('notification_id',notice);
    END IF;
    INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, execution, context, state)
    VALUES (export_key, 'bloodline.catalog.data-export', export_key, details,
        jsonb_build_object('tenant', t, 'subject', who), 'done')
    RETURNING extract(epoch FROM created_at AT TIME ZONE 'UTC')::bigint INTO created_epoch;

    RETURN jsonb_build_object('transaction_id', export_key,
        'export', details || jsonb_build_object('created_at', created_epoch));
END;
$$;

CREATE FUNCTION shop.api_dataexports_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_export(t, who, body, 'products')
$$;

CREATE FUNCTION shop.api_dataexports_inventory(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_export(t, who, body, 'inventory')
$$;

GRANT SELECT, INSERT (id, workflow_id, transaction_id, execution, context, state),
    UPDATE (execution, state, updated_at) ON public.workflow_execution TO shop;
GRANT SELECT (id, deleted_at, metadata) ON public.stock_location TO shop;
