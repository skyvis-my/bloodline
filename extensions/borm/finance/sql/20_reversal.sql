SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE reversals (
    tenant text NOT NULL,
    original text NOT NULL,
    correction text NOT NULL,
    PRIMARY KEY (tenant, original, correction),
    UNIQUE (tenant, correction),
    FOREIGN KEY (tenant, original) REFERENCES instructions (tenant, id),
    FOREIGN KEY (tenant, correction) REFERENCES instructions (tenant, id),
    CHECK (original <> correction)
);

-- Registered reversals are permanent linkage evidence and stay one level deep:
-- a reversal original is never itself a correction and a correction never spawns a reversal.
CREATE FUNCTION reject_reversal_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'reversals are immutable' USING ERRCODE = '23514';
END;
$$;

CREATE TRIGGER reversals_immutable
BEFORE UPDATE OR DELETE OR TRUNCATE ON reversals
FOR EACH STATEMENT EXECUTE FUNCTION reject_reversal_change();

CREATE FUNCTION hp.reverse_post(p_tenant text, p_original_id text, p_correction_id text, p_actor text, p_key text)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
    first_row hp.instructions%ROWTYPE;
    second_row hp.instructions%ROWTYPE;
    orig hp.instructions%ROWTYPE;
    corr hp.instructions%ROWTYPE;
    linked boolean;
    reversed bigint;
    outcome text;
BEGIN
    IF p_tenant IS NULL OR btrim(p_tenant) = ''
       OR p_original_id IS NULL OR btrim(p_original_id) = ''
       OR p_correction_id IS NULL OR btrim(p_correction_id) = '' THEN
        RETURN 'denied';
    END IF;

    IF p_original_id = p_correction_id THEN
        RETURN 'denied';
    END IF;

    SELECT * INTO first_row FROM hp.instructions
     WHERE tenant = p_tenant AND id = LEAST(p_original_id, p_correction_id)
       FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;
    SELECT * INTO second_row FROM hp.instructions
     WHERE tenant = p_tenant AND id = GREATEST(p_original_id, p_correction_id)
       FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    IF first_row.id = p_original_id THEN
        orig := first_row;
        corr := second_row;
    ELSE
        orig := second_row;
        corr := first_row;
    END IF;

    IF NOT orig.posted THEN
        RETURN 'denied';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.reversals WHERE tenant = p_tenant AND correction = p_original_id)
       OR EXISTS (SELECT 1 FROM hp.reversals WHERE tenant = p_tenant AND original = p_correction_id) THEN
        RETURN 'denied';
    END IF;

    IF corr.src IS DISTINCT FROM orig.dst OR corr.dst IS DISTINCT FROM orig.src
       OR corr.currency IS DISTINCT FROM orig.currency THEN
        RETURN 'denied';
    END IF;

    SELECT original = p_original_id INTO linked FROM hp.reversals
     WHERE tenant = p_tenant AND correction = p_correction_id;

    IF linked IS NULL THEN
        IF corr.posted THEN RETURN 'denied'; END IF;
        SELECT COALESCE(sum(i.amount), 0) INTO reversed
          FROM hp.reversals r
          JOIN hp.instructions i ON i.tenant = r.tenant AND i.id = r.correction
         WHERE r.tenant = p_tenant AND r.original = p_original_id;
        IF corr.amount > orig.amount - reversed THEN
            RETURN 'denied';
        END IF;
    ELSIF NOT linked THEN
        RETURN 'denied';
    END IF;

    outcome := hp.post(p_tenant, p_correction_id, p_actor, p_key);

    IF outcome = 'posted' THEN
        INSERT INTO hp.reversals (tenant, original, correction)
        VALUES (p_tenant, p_original_id, p_correction_id)
        ON CONFLICT (tenant, correction) DO NOTHING;
    END IF;

    RETURN outcome;
END;
$$;
