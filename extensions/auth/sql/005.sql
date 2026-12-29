-- Bloodline auth add-on: the throttle bucket take, and the bounded sweep that retires dead buckets.
--
-- Apply after 001.sql. This file owns no table. 001.sql created auth.limits with (scope, key) as the whole
-- primary key, sized the digest grammar a key has to satisfy, and built auth_limits_stale, which is the read
-- path the sweep below is shaped around. What is here is the one decision every limited request takes and the
-- cleanup that keeps that decision finite.
--
-- The clock is passed in, in unix seconds, exactly as 003.sql passes it to the challenge insert and exactly as
-- 004.sql passes it to the resolver. It is not a convenience: 001.sql says a bucket is refilled by the service
-- rather than by the clock in the database, so the instant that decides whether a window has closed has to be
-- the one the service already tested its own limits against. It is also what makes a throttle testable at
-- all -- an injected clock moves a window without waiting it out or touching the server's. A NULL clock raises
-- rather than being ignored, for the reason 004.sql gives: STRICT would answer no rows at all, and a limiter
-- that reports nothing reads as silence rather than as a caller bug.
--
-- One statement is the whole decision. The INSERT seeds a bucket that does not exist yet, the ON CONFLICT DO
-- UPDATE spends one token from a bucket that does, and the row lock PostgreSQL takes to resolve the conflict
-- is the serialization -- there is no read-then-write window for a second caller to slip through, and two
-- simultaneous first requests still leave one row and two verdicts. Nothing here takes a cost argument: one
-- limited request spends one token, and an operation that ought to count for more is a different scope.
--
-- A denial writes nothing, and that is the point. The state a denial would have stored -- the token count, the
-- window it sits inside -- is the state already on the row, so the write would buy no accuracy, while a
-- throttle that answered every rejected request with an UPDATE would turn a flood into a write storm against
-- the store it exists to protect. The verdict is still complete, because the tokens the caller is owed are
-- zero and the deadline is the one the running window already names.
--
-- A window begins on the request that ends it. The reset is measured from the stored start, never from p_now,
-- so a clock that reads behind the row can neither replenish a spent bucket nor lengthen one that is already
-- running nor move a deadline another caller was told about. The bounds keep that arithmetic honest as well as
-- tidy: p_window is capped at 86400 seconds because that is the ceiling Limits.new gives a window, and p_now
-- has to be past the epoch because a zero clock would make every bucket in the table look expired and hand a
-- full refill to whoever asked.
--
-- The answer carries the same fields as the Verdict in bloodline/security/protection.blood, in seconds, so the
-- durable bucket and the process-local ledger stamp identical headers and both feed the single 429 in
-- responses.blood. remaining is zero on a denial there too, and retry_after never reports less than a whole
-- second: a client told to come back in no time has been told to hammer.
--
-- Commit the take with the request it limited. A take inside a transaction that later rolls back hands the
-- token straight back, which is how a wrong code becomes a free guess -- the same reason 003.sql insists a
-- failed verification still commits. It is also why the take belongs ahead of any work that can fail on
-- purpose: the row lock the conflict takes runs to the caller's commit, so a take made inside the transaction
-- that mails the code holds that bucket for the length of the send.

CREATE FUNCTION auth.take_limit(p_scope text, p_key text, p_now bigint,
    p_capacity bigint, p_window bigint)
RETURNS TABLE (allowed boolean, remaining bigint, reset_at bigint, retry_after bigint)
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_spent boolean;
    v_tokens bigint;
    v_start bigint;
BEGIN
    -- Stricter than the column CHECKs it stands in front of, on purpose. Both anchors are absolute rather than
    -- ^ and $ because those match per line here, and a key that carries a newline is one identity two readers
    -- spell differently -- and a key is a digest the service computed, so a key that fails this did not reach
    -- here by accident. A malformed scope or key is therefore raised, not denied: a denial would dress a
    -- broken caller up as throttled traffic and hide it for the whole window.
    IF p_scope IS NULL OR p_scope !~ '\A[a-z][a-z0-9_-]{0,31}\Z' THEN
        RAISE EXCEPTION 'take_limit needs a scope in [a-z][a-z0-9_-] up to 32 characters'
            USING ERRCODE = '22023';
    END IF;
    IF p_key IS NULL OR p_key !~ '\A[0-9a-f]{16,64}\Z' THEN
        RAISE EXCEPTION 'take_limit needs a lower-hex bucket key of 16 to 64 characters'
            USING ERRCODE = '22023';
    END IF;
    IF p_now IS NULL OR p_now <= 0 THEN
        RAISE EXCEPTION 'take_limit needs a clock past the epoch' USING ERRCODE = '22023';
    END IF;
    IF p_capacity IS NULL OR p_capacity < 1 OR p_capacity > 1000000 THEN
        RAISE EXCEPTION 'take_limit needs a capacity between 1 and 1000000' USING ERRCODE = '22023';
    END IF;
    IF p_window IS NULL OR p_window < 1 OR p_window > 86400 THEN
        RAISE EXCEPTION 'take_limit needs a window between 1 and 86400 seconds' USING ERRCODE = '22023';
    END IF;

    -- A new bucket is seeded with this request already paid for, so the first request of a window needs no
    -- second statement, and DO UPDATE waits out a racing first writer instead of raising a unique violation the
    -- caller would have to know how to retry. The alias names the row as it stands once that wait is over,
    -- which is what makes the arithmetic below the current one rather than a stale reading of it.
    INSERT INTO auth.limits AS l (scope, key, tokens, capacity, version, updated_at)
        VALUES (p_scope, p_key, p_capacity - 1, p_capacity, 1, p_now)
        ON CONFLICT (scope, key) DO UPDATE SET
            tokens = CASE WHEN p_now >= l.updated_at + p_window THEN p_capacity - 1
                          ELSE least(l.tokens, p_capacity) - 1 END,
            capacity = p_capacity,
            version = l.version + 1,
            updated_at = CASE WHEN p_now >= l.updated_at + p_window THEN p_now ELSE l.updated_at END
            WHERE l.tokens > 0 OR p_now >= l.updated_at + p_window
        RETURNING l.tokens, l.updated_at INTO v_tokens, v_start;

    GET DIAGNOSTICS v_spent = ROW_COUNT;

    -- Denied, so nothing was written and no row came back. Read the window the caller has to wait out, without
    -- locking anything: the verdict above is already committed to by the statement that took the lock, and this
    -- read can only ever lag it, which is the safe direction for a hint. If the sweep deleted the row between
    -- the two statements, the window is reported as starting now rather than as gone, because a bucket nobody
    -- can see is still a bucket that said no.
    IF NOT v_spent THEN
        SELECT l.tokens, l.updated_at INTO v_tokens, v_start FROM auth.limits AS l
         WHERE l.scope = p_scope AND l.key = p_key;
        IF v_start IS NULL THEN
            v_start := p_now;
        END IF;
    END IF;

    RETURN QUERY SELECT
        v_spent,
        CASE WHEN v_spent THEN greatest(0, v_tokens) ELSE 0::bigint END,
        v_start + p_window,
        CASE WHEN v_spent THEN 0::bigint ELSE greatest(1, v_start + p_window - p_now) END;
END;
$$;

-- Retire dead buckets in one bounded batch. Returns how many it deleted.
--
-- A bucket whose window has closed carries no information the next request cannot rebuild: an unknown key is
-- seeded full, so removing an expired row is invisible to the following decision, while removing one that is
-- still inside its window is how a throttle becomes free. Age is therefore measured against updated_at alone,
-- which is the window start and the last touch both, and which auth_limits_stale from 001.sql already orders
-- oldest first -- the delete then goes to the primary key, so a bounded sweep stays inside an index at both
-- ends rather than sorting the table.
--
-- p_idle_seconds belongs to the caller for the reason the plan gives about retention: it has to survive a
-- restore and a doctor can print it. It is not the idle time of one scope, because a bucket is keyed without
-- one, so the honest value is the longest window the service configures anywhere, and a sweep run with anything
-- shorter can retire a bucket that was still counting. The ceiling is 30 days so that a mistyped window cannot
-- quietly turn cleanup into a no-op that leaves the table growing.
--
-- Both bounds are load-bearing rather than defensive, as in 004.sql: a NULL batch reaches LIMIT as no limit at
-- all, and an unbounded delete takes every row the predicate names, holds those locks for the length of the
-- statement and writes the whole set in one commit, which is how cleanup becomes the thing monitoring notices.
-- The ceiling on p_batch is 2000 because that is where the plan stops being honest: measured on a half-million
-- row table, a batch that size drives an ordered auth_limits_stale scan into a limits_pkey probe per row, and
-- the 5000 the sessions sweep allows flips the join into a sequential read of the whole table to retire the
-- same 5000 rows. A sweep is supposed to be cheaper than the traffic it cleans up after.
-- SKIP LOCKED, in the shape 006.sql gives retire_delivery, is what keeps the sweep off the sign-in path from
-- the other direction: a bucket a request is spending right now is left for the next tick rather than waited
-- on, so a sweep can never become the tail a throttled request queues behind. Two sweeps run together and both
-- succeed, each taking the rows the other did not lock.
CREATE FUNCTION auth.prune_limits(p_now bigint, p_idle_seconds bigint, p_batch integer)
RETURNS bigint
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_cutoff bigint;
    v_removed bigint;
BEGIN
    IF p_now IS NULL OR p_now <= 0 THEN
        RAISE EXCEPTION 'prune_limits needs a clock past the epoch' USING ERRCODE = '22023';
    END IF;
    IF p_idle_seconds IS NULL OR p_idle_seconds NOT BETWEEN 1 AND 2592000 THEN
        RAISE EXCEPTION 'prune_limits needs an idle window between 1 and 2592000 seconds'
            USING ERRCODE = '22023';
    END IF;
    IF p_batch IS NULL OR p_batch NOT BETWEEN 1 AND 2000 THEN
        RAISE EXCEPTION 'prune_limits needs a batch between 1 and 2000 rows' USING ERRCODE = '22023';
    END IF;

    v_cutoff := p_now - p_idle_seconds;

    DELETE FROM auth.limits AS l
     USING (SELECT stale.scope, stale.key FROM auth.limits AS stale
             WHERE stale.updated_at < v_cutoff
             ORDER BY stale.updated_at, stale.scope, stale.key
             LIMIT p_batch
             FOR UPDATE SKIP LOCKED) AS due
     WHERE l.scope = due.scope AND l.key = due.key;

    GET DIAGNOSTICS v_removed = ROW_COUNT;
    RETURN v_removed;
END;
$$;

-- The take is a request-path entry point, beside the reads 001.sql sized for the auth login. Retiring age is
-- not: it deletes every bucket one predicate can reach, so it belongs to the maintenance login auth doctor
-- schedules rather than to whatever login answers a sign-in.
REVOKE ALL ON FUNCTION auth.take_limit(text, text, bigint, bigint, bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION auth.prune_limits(bigint, bigint, integer) FROM PUBLIC;
