-- A single tenant and fixed beneficiary keep the wire example small.
INSERT INTO controls.roles VALUES ('demo','maker',true,false), ('demo','checker',false,true);
INSERT INTO controls.limits VALUES ('demo','alice','MYR',100000,200000);
SELECT ledger.post('demo','seed:opening','MYR','treasury','alice',100000);

CREATE TABLE banking.receipts (
    command_key text PRIMARY KEY,
    intent jsonb NOT NULL
);

CREATE FUNCTION banking.execute(actor text, op text, k text, src text, dst text, qty bigint, ref text)
RETURNS text LANGUAGE plpgsql STRICT SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    payload jsonb := jsonb_build_array(actor,op,src,dst,qty,ref);
    saved jsonb;
    proposal controls.requests%ROWTYPE;
    result text;
    posted bigint;
    reserved bigint;
BEGIN
    -- Check the current role before reading balances or replaying a receipt.
    IF $1 IN ('maker','checker') THEN
        PERFORM FROM controls.roles r WHERE r.tenant='demo' AND r.actor=$1
            AND (($1='maker' AND r.can_make) OR ($1='checker' AND r.can_check)) FOR SHARE;
        IF NOT FOUND THEN RETURN 'denied'; END IF;
    END IF;
    IF op = 'balance' AND actor = 'maker' AND ref IN ('alice','bob') THEN
        SELECT ledger.balance('demo','MYR',ref), banking.reserved(ref) INTO posted,reserved;
        RETURN json_build_object('posted',posted,'available',posted-reserved)::text;
    ELSIF op = 'reconcile' AND actor = 'auditor' THEN
        IF EXISTS (SELECT FROM ledger.reconcile('demo')) THEN RETURN 'conflict'; END IF;
        RETURN 'ok';
    END IF;
    IF NOT ((actor = 'maker' AND op IN ('propose','transfer','hold','release'))
         OR (actor = 'checker' AND op IN ('approve','settle','reverse'))) THEN RETURN 'denied'; END IF;
    IF k COLLATE "C" !~ '^[a-z][a-z0-9-]{0,47}$' THEN RETURN 'invalid'; END IF;
    IF op IN ('propose','hold') THEN
        IF src <> 'alice' OR dst <> 'bob' OR qty NOT BETWEEN 1 AND 1000000 OR ref <> '' THEN
            RETURN 'invalid';
        END IF;
    ELSIF src <> '' OR dst <> '' OR qty <> 0 OR ref COLLATE "C" !~ '^[a-z][a-z0-9-]{0,47}$' THEN
        RETURN 'invalid';
    END IF;

    -- All writes through this single-tenant endpoint serialize before reading funds.
    PERFORM pg_advisory_xact_lock(76312,1);
    SELECT intent INTO saved FROM banking.receipts WHERE command_key=k;
    IF FOUND THEN RETURN CASE WHEN saved=payload THEN 'ok' ELSE 'conflict' END; END IF;
    CASE op
    WHEN 'propose' THEN
        IF NOT controls.propose('demo',actor,k,src,dst,1,qty,'MYR') THEN RETURN 'denied'; END IF;
    WHEN 'approve' THEN
        IF NOT controls.approve('demo',actor,ref) THEN RETURN 'denied'; END IF;
    WHEN 'transfer' THEN
        SELECT * INTO proposal FROM controls.requests WHERE tenant='demo' AND request_id=ref FOR UPDATE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        IF ledger.balance('demo','MYR','alice') - banking.reserved('alice') < proposal.amount THEN RETURN 'funds'; END IF;
        IF NOT controls.consume('demo',actor,ref,'alice','bob',1,proposal.amount,'MYR') THEN RETURN 'denied'; END IF;
        result := banking.transfer_action(op,k,'alice','bob',proposal.amount,NULL);
        IF result <> 'ok' THEN RAISE EXCEPTION 'posting failed'; END IF;
    WHEN 'reverse' THEN
        result := banking.transfer_action(op,k,NULL,NULL,NULL,ref);
    ELSE
        IF op='hold' AND ledger.balance('demo','MYR',src) - banking.reserved(src) < qty THEN RETURN 'funds'; END IF;
        result := banking.hold_action(op,k,src,dst,qty,ref);
    END CASE;
    IF result IS NOT NULL AND result <> 'ok' THEN RETURN result; END IF;
    INSERT INTO banking.receipts VALUES (k,payload);
    RETURN 'ok';
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA banking FROM PUBLIC;
GRANT USAGE ON SCHEMA banking TO banking_app;
GRANT EXECUTE ON FUNCTION banking.execute TO banking_app;
