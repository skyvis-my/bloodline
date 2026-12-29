DO $$
DECLARE
    deadline CONSTANT timestamptz := now() + interval '1 hour';
BEGIN
    IF hp.reserve('t', 'h1', 'a', 400, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reserving 400 against 1000 available on a failed';
    END IF;
    IF (SELECT count(*) FROM holds) IS DISTINCT FROM 1
       OR (SELECT account FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 'a'
       OR (SELECT amount FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400
       OR (SELECT captured FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 0
       OR (SELECT released FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM false
       OR (SELECT expires_at FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM deadline THEN
        RAISE EXCEPTION 'Expected one live unreleased hold of 400 expiring when requested';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600
       OR hp.available('t', 'b') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Expected available to drop to 600 on a and stay 0 on b';
    END IF;
    IF (SELECT count(*) FROM accounts
        WHERE tenant = 't' AND revision = 0
          AND (id, balance) IN (('a', 1000), ('b', 0))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Reserving must not move balances or revisions';
    END IF;
    IF EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM receipts)
       OR EXISTS (SELECT 1 FROM audit)
       OR EXISTS (SELECT 1 FROM outbox) THEN
        RAISE EXCEPTION 'Reserving must not post money or leave delivery evidence';
    END IF;

    IF hp.reserve('t', 'h1', 'a', 400, deadline) IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Exact retry of an existing hold must replay';
    END IF;
    IF (SELECT count(*) FROM holds) IS DISTINCT FROM 1
       OR (SELECT amount FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400
       OR hp.available('t', 'a') IS DISTINCT FROM 600 THEN
        RAISE EXCEPTION 'Replay must neither stack a second hold nor spend available twice';
    END IF;

    IF hp.reserve('t', 'h1', 'a', 500, deadline) IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'Same hold id with a changed amount must conflict';
    END IF;
    IF hp.reserve('t', 'h1', 'b', 400, deadline) IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'Same hold id moved to another account must conflict';
    END IF;
    IF (SELECT count(*) FROM holds) IS DISTINCT FROM 1
       OR EXISTS (SELECT 1 FROM holds WHERE tenant = 't' AND account = 'b')
       OR (SELECT account FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 'a'
       OR (SELECT amount FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400
       OR (SELECT captured FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 0
       OR (SELECT released FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM false
       OR (SELECT expires_at FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM deadline
       OR hp.available('t', 'a') IS DISTINCT FROM 600
       OR hp.available('t', 'b') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'A conflicting reservation must leave the original hold and available untouched';
    END IF;
    IF (SELECT count(*) FROM accounts
        WHERE tenant = 't' AND revision = 0 AND (id, balance) IN (('a', 1000), ('b', 0))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Replay and conflict must not move balances or revisions';
    END IF;

    IF hp.reserve('t', ' ', 'a', 400, deadline) IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A blank hold id was accepted';
    END IF;
    IF hp.reserve('t', 'h-zero', 'a', 0, deadline) IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A zero reservation was accepted';
    END IF;
    IF hp.reserve('t', 'h-negative', 'a', -400, deadline) IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A negative reservation was accepted';
    END IF;
    IF (SELECT count(*) FROM holds) IS DISTINCT FROM 1
       OR (SELECT amount FROM holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400
       OR hp.available('t', 'a') IS DISTINCT FROM 600 THEN
        RAISE EXCEPTION 'Denied reservations must leave the live hold and available untouched';
    END IF;
END $$;
