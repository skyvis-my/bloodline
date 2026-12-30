ALTER TABLE market.returns
    DROP CONSTRAINT returns_status_check,
    DROP CONSTRAINT returns_order_unique,
    ADD COLUMN admin_draft boolean NOT NULL DEFAULT false,
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version>0),
    ADD COLUMN actions jsonb NOT NULL DEFAULT '[]',
    ADD COLUMN details jsonb NOT NULL DEFAULT '{}',
    ADD COLUMN received_at timestamptz,
    ADD CHECK (status IN ('draft','withdrawn','requested','approved','receiving','received'));
CREATE UNIQUE INDEX returns_live_order ON market.returns(tenant,order_id) WHERE status <> 'withdrawn';

CREATE FUNCTION market.return_options(t text, phase text, data jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    allowed text[];
BEGIN
    allowed := CASE phase
        WHEN 'create' THEN ARRAY['order_id','location_id','description','internal_note','no_notification','metadata']
        WHEN 'update' THEN ARRAY['location_id','no_notification','metadata']
        WHEN 'request' THEN ARRAY['no_notification']
        WHEN 'receive' THEN ARRAY['description','internal_note','metadata']
        WHEN 'confirm' THEN ARRAY['no_notification']
        ELSE ARRAY[]::text[] END;
    IF jsonb_typeof(data)<>'object' THEN RETURN 'invalid'; END IF;
    IF data - allowed <> '{}' OR (phase='create' AND NOT data ? 'order_id')
        OR (phase='update' AND data='{}') OR EXISTS (
        SELECT FROM jsonb_each(data) WHERE CASE
            WHEN key='metadata' THEN jsonb_typeof(value) NOT IN ('object','null')
            WHEN key='no_notification' THEN jsonb_typeof(value)<>'boolean'
            ELSE jsonb_typeof(value)<>'string' OR octet_length(value::text)>1026 END
    ) THEN RETURN 'invalid'; END IF;
    IF data ? 'location_id' AND NOT EXISTS (SELECT FROM market.locations WHERE tenant=t AND id=data->>'location_id')
    THEN RETURN 'missing'; END IF;
    RETURN 'ok';
END $$;
