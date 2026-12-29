-- Install as the trusted migration owner in one transaction.
CREATE SCHEMA IF NOT EXISTS controls;
REVOKE ALL ON SCHEMA controls FROM PUBLIC;

-- Actor IDs must identify canonical principals, never login aliases.
CREATE TABLE IF NOT EXISTS controls.roles (
    tenant text CHECK (octet_length(tenant) BETWEEN 1 AND 128),
    actor text CHECK (octet_length(actor) BETWEEN 1 AND 128),
    can_make boolean NOT NULL DEFAULT false,
    can_check boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant, actor)
);

CREATE TABLE IF NOT EXISTS controls.limits (
    tenant text,
    source text CHECK (octet_length(source) BETWEEN 1 AND 128),
    currency text CHECK (currency COLLATE "C" ~ '^[A-Z]{3}$'),
    per_transfer bigint NOT NULL CHECK (per_transfer > 0),
    daily bigint NOT NULL CHECK (daily >= per_transfer),
    PRIMARY KEY (tenant, source, currency)
);

CREATE TABLE IF NOT EXISTS controls.spending (
    tenant text,
    source text,
    currency text,
    day date,
    spent bigint NOT NULL CHECK (spent > 0),
    PRIMARY KEY (tenant, source, currency, day)
);

CREATE TABLE IF NOT EXISTS controls.requests (
    tenant text,
    request_id text CHECK (octet_length(request_id) BETWEEN 1 AND 128),
    maker text NOT NULL,
    source text NOT NULL,
    beneficiary text NOT NULL CHECK (octet_length(beneficiary) BETWEEN 1 AND 128),
    beneficiary_version bigint NOT NULL CHECK (beneficiary_version > 0),
    amount bigint NOT NULL CHECK (amount > 0),
    currency text NOT NULL,
    expires_at timestamptz NOT NULL,
    checker text CHECK (checker <> maker),
    consumed boolean NOT NULL DEFAULT false CHECK (NOT consumed OR checker IS NOT NULL),
    PRIMARY KEY (tenant, request_id)
);

CREATE TABLE IF NOT EXISTS controls.audit (
    tenant text,
    request_id text,
    event text CHECK (event IN ('proposed','approved','consumed')),
    actor text NOT NULL,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (tenant, request_id, event),
    FOREIGN KEY (tenant, request_id) REFERENCES controls.requests
);

CREATE OR REPLACE FUNCTION controls.propose(
    t text, m text, id text, src text, dest text, ver bigint, units bigint, ccy text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF (octet_length(id) BETWEEN 1 AND 128 AND octet_length(dest) BETWEEN 1 AND 128
        AND ver > 0 AND units > 0) IS NOT TRUE THEN RETURN false; END IF;
    PERFORM FROM controls.roles WHERE tenant=t AND actor=m AND can_make FOR SHARE;
    IF NOT FOUND THEN RETURN false; END IF;
    PERFORM FROM controls.limits WHERE tenant=t AND source=src AND currency=ccy
        AND per_transfer >= units FOR SHARE;
    IF NOT FOUND THEN RETURN false; END IF;

    INSERT INTO controls.requests
        (tenant,request_id,maker,source,beneficiary,beneficiary_version,amount,currency,expires_at)
    VALUES (t,id,m,src,dest,ver,units,ccy,clock_timestamp()+interval '5 minutes')
    ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO controls.audit (tenant,request_id,event,actor) VALUES (t,id,'proposed',m);
    RETURN true;
END $$;

CREATE OR REPLACE FUNCTION controls.approve(t text, c text, id text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    m text;
BEGIN
    SELECT maker INTO m FROM controls.requests
    WHERE tenant=t AND request_id=id AND checker IS NULL AND maker<>c FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    PERFORM FROM controls.roles WHERE tenant=t AND actor=m AND can_make FOR SHARE;
    IF NOT FOUND THEN RETURN false; END IF;
    PERFORM FROM controls.roles WHERE tenant=t AND actor=c AND can_check FOR SHARE;
    IF NOT FOUND THEN RETURN false; END IF;

    UPDATE controls.requests SET checker=c
    WHERE tenant=t AND request_id=id AND expires_at>clock_timestamp();
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO controls.audit (tenant,request_id,event,actor) VALUES (t,id,'approved',c);
    RETURN true;
END $$;

CREATE OR REPLACE FUNCTION controls.consume(
    t text, m text, id text, src text, dest text, ver bigint, units bigint, ccy text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    r controls.requests%ROWTYPE;
    cap bigint;
    checked_at timestamptz;
BEGIN
    SELECT * INTO r FROM controls.requests
    WHERE tenant=t AND request_id=id AND maker=m AND source=src AND beneficiary=dest
      AND beneficiary_version=ver AND amount=units AND currency=ccy
      AND checker IS NOT NULL AND NOT consumed FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    PERFORM FROM controls.roles WHERE tenant=t AND actor=m AND can_make FOR SHARE;
    IF NOT FOUND THEN RETURN false; END IF;
    PERFORM FROM controls.roles WHERE tenant=t AND actor=r.checker AND can_check FOR SHARE;
    IF NOT FOUND THEN RETURN false; END IF;

    -- Serialize debits per account/currency before sampling the expiry and UTC date.
    SELECT daily INTO cap FROM controls.limits
    WHERE tenant=t AND source=src AND currency=ccy AND per_transfer>=units FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    checked_at := clock_timestamp();
    IF checked_at >= r.expires_at THEN RETURN false; END IF;
    INSERT INTO controls.spending AS s (tenant,source,currency,day,spent)
    VALUES (t,src,ccy,(checked_at AT TIME ZONE 'UTC')::date,units)
    ON CONFLICT (tenant,source,currency,day) DO UPDATE
        SET spent=s.spent+units WHERE s.spent <= cap-units;
    IF NOT FOUND THEN RETURN false; END IF;

    UPDATE controls.requests SET consumed=true WHERE tenant=t AND request_id=id;
    INSERT INTO controls.audit (tenant,request_id,event,actor,occurred_at)
    VALUES (t,id,'consumed',m,checked_at);
    RETURN true;
END $$;

REVOKE ALL ON FUNCTION controls.propose, controls.approve, controls.consume FROM PUBLIC;
