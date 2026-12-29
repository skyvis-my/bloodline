BEGIN;

CREATE FUNCTION banking.inject_receipt_failure() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF banking.reserved('alice') IS DISTINCT FROM 100 THEN
        RAISE EXCEPTION 'Expected the hold to exist before inserting its receipt';
    END IF;
    RAISE EXCEPTION 'Injected banking receipt insert failure' USING ERRCODE = 'P6001';
END;
$$;

CREATE TRIGGER inject_receipt_failure BEFORE INSERT ON banking.receipts
    FOR EACH ROW EXECUTE FUNCTION banking.inject_receipt_failure();

DO $$
BEGIN
    IF banking.reserved('alice') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Rollback fixture requires Alice to start with no reservation';
    END IF;

    BEGIN
        PERFORM banking.execute('maker', 'hold', 'fault', 'alice', 'bob', 100, '');
        RAISE EXCEPTION 'Expected the injected receipt insert failure';
    EXCEPTION WHEN SQLSTATE 'P6001' THEN
        NULL;
    END;

    IF banking.reserved('alice') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Failed receipt insertion left a reservation';
    END IF;
END;
$$;

DROP TRIGGER inject_receipt_failure ON banking.receipts;

DO $$
BEGIN
    IF banking.execute('maker', 'hold', 'fault', 'alice', 'bob', 100, '') IS DISTINCT FROM 'ok' THEN
        RAISE EXCEPTION 'Retry of the same hold after receipt failure must succeed';
    END IF;
    IF banking.reserved('alice') IS DISTINCT FROM 100 THEN
        RAISE EXCEPTION 'Retry must reserve exactly 100 for Alice';
    END IF;
END;
$$;

ROLLBACK;

-- Denial while consuming the daily limit also rolls back the checker's approval.
BEGIN;
DO $$
BEGIN
    IF banking.execute('maker','hold','daily','alice','bob',100,'') <> 'ok' THEN
        RAISE EXCEPTION 'reservation failed';
    END IF;
    UPDATE controls.limits SET per_transfer=100,daily=100;
    INSERT INTO controls.spending VALUES ('demo','alice','MYR',(clock_timestamp() AT TIME ZONE 'UTC')::date,1);
    IF banking.execute('checker','settle','settled','','',0,'daily') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'settlement exceeded the daily cap';
    END IF;
    IF EXISTS (SELECT FROM controls.requests WHERE checker IS NOT NULL)
       OR banking.reserved('alice') <> 100 THEN
        RAISE EXCEPTION 'denied settlement changed approval or hold';
    END IF;
    UPDATE controls.limits SET per_transfer=1000,daily=1000;
    IF banking.execute('checker','settle','settled','','',0,'daily') <> 'ok' THEN
        RAISE EXCEPTION 'settlement retry failed';
    END IF;
    IF ledger.balance('demo','MYR','bob') <> 100 OR banking.reserved('alice') <> 0 THEN
        RAISE EXCEPTION 'settlement retry posted incorrect balance';
    END IF;
END $$;
ROLLBACK;

-- A receipt failure after posting must also restore the one-use approval.
BEGIN;
CREATE FUNCTION banking.fail_posted_receipt() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF ledger.balance('demo','MYR','bob') IS DISTINCT FROM 25 THEN
        RAISE EXCEPTION 'expected posting before receipt';
    END IF;
    RAISE EXCEPTION 'injected after posting' USING ERRCODE = 'P6003';
END $$;
CREATE TRIGGER fail_posted_receipt BEFORE INSERT ON banking.receipts
    FOR EACH ROW WHEN (NEW.command_key='pay') EXECUTE FUNCTION banking.fail_posted_receipt();
DO $$
BEGIN
    PERFORM banking.execute('maker','propose','proposal','alice','bob',25,'');
    PERFORM banking.execute('checker','approve','review','','',0,'proposal');
    BEGIN
        PERFORM banking.execute('maker','transfer','pay','','',0,'proposal');
        RAISE EXCEPTION 'expected receipt failure';
    EXCEPTION WHEN SQLSTATE 'P6003' THEN NULL;
    END;
    IF ledger.balance('demo','MYR','bob') <> 0 OR EXISTS (SELECT FROM controls.spending)
       OR EXISTS (SELECT FROM controls.requests WHERE consumed)
       OR EXISTS (SELECT FROM ledger.journal WHERE command_id='pay') THEN
        RAISE EXCEPTION 'partial transfer survived rollback';
    END IF;
END $$;
DROP TRIGGER fail_posted_receipt ON banking.receipts;
DO $$
BEGIN
    IF banking.execute('maker','transfer','pay','','',0,'proposal') IS DISTINCT FROM 'ok' THEN
        RAISE EXCEPTION 'transfer retry failed';
    END IF;
    IF ledger.balance('demo','MYR','bob') <> 25 THEN RAISE EXCEPTION 'retry balance mismatch'; END IF;
END $$;
ROLLBACK;
