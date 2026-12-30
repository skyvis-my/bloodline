ALTER TABLE market.locations ALTER COLUMN country DROP NOT NULL,
    ADD COLUMN address jsonb;

CREATE FUNCTION market.valid_site_address(a jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT CASE WHEN jsonb_typeof(a) <> 'object' THEN false ELSE
        a ?& ARRAY['address_1','country_code']
        AND a - ARRAY['address_1','address_2','company','city','country_code',
            'phone','province','postal_code','metadata'] = '{}'::jsonb
        AND NOT EXISTS (SELECT FROM jsonb_each(a) f WHERE
            CASE WHEN key='metadata' THEN jsonb_typeof(value)<>'object'
            ELSE jsonb_typeof(value)<>'string' OR btrim(a->>key)=''
                OR octet_length(a->>key)>512 END)
    END
$$;

ALTER TABLE market.locations ADD CONSTRAINT valid_site_address CHECK (
    address IS NULL OR (jsonb_typeof(address->'id')='string' AND address ? 'id'
        AND market.valid_site_address(address-'id')));
CREATE UNIQUE INDEX location_address_key ON market.locations(tenant,(address->>'id'))
    WHERE address IS NOT NULL;
