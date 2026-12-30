CREATE UNIQUE INDEX one_billing_address ON market.addresses(tenant,subject) WHERE is_default_billing;
CREATE UNIQUE INDEX one_shipping_address ON market.addresses(tenant,subject) WHERE is_default_shipping;

CREATE FUNCTION market.customer_patch(t text, cid text, data jsonb, creating boolean, storefront boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    meta jsonb := coalesce(data->'metadata','{}');
    removed text[];
BEGIN
    IF jsonb_typeof(data)<>'object' OR data='{}' THEN RETURN 'invalid'; END IF;
    IF (storefront AND NOT creating AND data ? 'email')
        OR data-ARRAY['email','company_name','first_name','last_name','phone','metadata']<>'{}'
        OR jsonb_typeof(meta)<>'object'
        OR EXISTS (SELECT FROM jsonb_each(data-'metadata') WHERE jsonb_typeof(value)<>'string'
            OR octet_length(value#>>'{}')>CASE key WHEN 'phone' THEN 32 WHEN 'email' THEN 254 ELSE 128 END
            OR (value#>>'{}'<>'' AND btrim(value#>>'{}')=''))
        OR (creating AND NOT data ? 'email')
        OR (data ? 'email' AND data->>'email' !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$')
        THEN RETURN 'invalid'; END IF;
    removed := ARRAY(SELECT key FROM jsonb_each(meta) WHERE value='""');
    IF creating THEN
        INSERT INTO market.customers(tenant,subject,email,first_name,last_name,phone,metadata,has_account,company_name)
        VALUES(t,cid,data->>'email',nullif(data->>'first_name',''),nullif(data->>'last_name',''),
            nullif(data->>'phone',''),meta-removed,storefront,data->>'company_name');
    ELSE
        UPDATE market.customers SET email=coalesce(data->>'email',email),
            company_name=nullif(coalesce(data->>'company_name',company_name),''),
            first_name=nullif(coalesce(data->>'first_name',first_name),''),
            last_name=nullif(coalesce(data->>'last_name',last_name),''),
            phone=nullif(coalesce(data->>'phone',phone),''),
            metadata=(metadata||meta)-removed,updated_at=CURRENT_TIMESTAMP
        WHERE tenant=t AND subject=cid AND (NOT storefront OR has_account);
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END IF;
    RETURN 'ok';
EXCEPTION WHEN unique_violation THEN RETURN CASE WHEN storefront THEN 'conflict' ELSE 'invalid' END;
END $$;

CREATE FUNCTION market.address_document(a market.addresses)
RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('id',a.id,'customer_id',a.subject,'address_name',a.address_name,
        'company',a.company,'first_name',a.first_name,'last_name',a.last_name,'metadata',a.metadata,
        'phone',a.phone,'city',a.city,'created_at',a.created_at,'updated_at',a.updated_at,
        'is_default_billing',a.is_default_billing,'is_default_shipping',a.is_default_shipping,
        'name',a.name,'line1',a.line1,'line2',a.line2,'country',a.country,'postal',a.postal,'state',a.state,
        'address_1',a.line1,'address_2',a.line2,
        'province',a.state,'postal_code',a.postal,'country_code',a.country)
$$;

CREATE FUNCTION market.save_address(t text, cid text, data jsonb, target text DEFAULT NULL)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    billing boolean := data->'is_default_billing'='true'::jsonb;
    shipping boolean := data->'is_default_shipping'='true'::jsonb;
    full_name text;
    previous market.addresses%ROWTYPE;
BEGIN
    IF jsonb_typeof(data)<>'object' OR data='{}' THEN RETURN 'invalid'; END IF;
    IF (data ? 'metadata' AND jsonb_typeof(data->'metadata')<>'object')
        OR data-ARRAY['company','address_name','metadata','first_name','last_name','address_1','address_2','city','province','postal_code',
            'country_code','phone','is_default_billing','is_default_shipping']<>'{}'
        OR EXISTS (SELECT FROM jsonb_each(data-'metadata') WHERE jsonb_typeof(value) <>
            CASE WHEN key IN ('is_default_billing','is_default_shipping') THEN 'boolean' ELSE 'string' END)
        THEN RETURN 'invalid'; END IF;
    PERFORM FROM market.customers WHERE tenant=t AND subject=cid FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF target IS NOT NULL THEN
        SELECT * INTO previous FROM market.addresses
            WHERE tenant=t AND subject=cid AND id=target FOR UPDATE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        IF NOT (data ?| ARRAY['first_name','last_name']) THEN full_name := previous.name; END IF;
    END IF;
    full_name := coalesce(full_name,btrim(concat_ws(' ',coalesce(data->>'first_name',previous.first_name),
        coalesce(data->>'last_name',previous.last_name))));
    IF full_name='' THEN RETURN 'invalid'; END IF;
    IF billing THEN UPDATE market.addresses SET is_default_billing=false
        WHERE tenant=t AND subject=cid AND is_default_billing; END IF;
    IF shipping THEN UPDATE market.addresses SET is_default_shipping=false
        WHERE tenant=t AND subject=cid AND is_default_shipping; END IF;
    IF target IS NOT NULL THEN
        UPDATE market.addresses SET name=full_name,
            company=coalesce(data->>'company',company),address_name=coalesce(data->>'address_name',address_name),
            metadata=metadata||coalesce(data->'metadata','{}'),
            first_name=coalesce(data->>'first_name',first_name),last_name=coalesce(data->>'last_name',last_name),
            line1=coalesce(data->>'address_1',line1),line2=coalesce(data->>'address_2',line2),
            city=coalesce(data->>'city',city),state=coalesce(data->>'province',state),
            postal=coalesce(data->>'postal_code',postal),country=coalesce(data->>'country_code',country),
            phone=coalesce(data->>'phone',phone),is_default_billing=coalesce(billing,is_default_billing),
            is_default_shipping=coalesce(shipping,is_default_shipping),updated_at=CURRENT_TIMESTAMP
        WHERE tenant=t AND subject=cid AND id=target;
        RETURN 'ok';
    END IF;
    INSERT INTO market.addresses(tenant,id,subject,name,first_name,last_name,line1,line2,city,state,
        postal,country,phone,is_default_billing,is_default_shipping,company,address_name,metadata)
    VALUES(t,'addr_'||replace(gen_random_uuid()::text,'-',''),cid,full_name,data->>'first_name',data->>'last_name',
        data->>'address_1',coalesce(data->>'address_2',''),data->>'city',coalesce(data->>'province',''),
        data->>'postal_code',data->>'country_code',coalesce(data->>'phone',''),coalesce(billing,false),coalesce(shipping,false),
        data->>'company',data->>'address_name',coalesce(data->'metadata','{}'));
    RETURN 'ok';
EXCEPTION WHEN check_violation OR data_exception THEN RETURN 'invalid';
END $$;
