-- Dispatch side of the delivery queue: the claim, the lease it takes out, and the bounded retry that ends
-- in quarantine. Apply after 001.sql, which creates auth.outbox and the partial index every read here uses.
-- This file creates no table, adds no column and alters nothing, so it applies to a queue that already has
-- rows on it, which is the state a re-enable meets.
--
-- The queue exists because a send cannot be a database call. auth.issue_code posts a row in the transaction
-- that settles a challenge, and a worker carries it out afterwards, so a slow sink stalls nobody's sign-in
-- and a crash between the two loses no message. Delivery is therefore at-least-once: a worker that dies after
-- the sink accepted the message, or whose lease lapsed mid-send, hands the same event to the next worker.
-- event_id is what makes that tolerable -- the recipient already holds a code, and one live code per
-- recipient is the challenge layer's guarantee, not this table's.
--
-- Nothing here reads payload. It is ciphertext the writer sealed, and the only path it has out of the
-- database is the one this file hands to a worker. There is no recipient column to join back either, for
-- the same reason 001.sql refuses one: the address a code goes to belongs to the account, and a dispatch
-- login that needed it would be a dispatch login that could read the directory.
--
-- Two clocks, and only one of them is the server's. Every instant compared -- the lease deadline, the
-- backoff, the quarantine stamp -- is the bigint of unix seconds the caller passed, per the rule in
-- 001.sql, so an injected clock drives a retry test without waiting for a wall clock or a sleep, and a lease
-- is judged against the deadline the queue stored rather than against whichever clock a settlement happens
-- to reach. p_now is a parameter for that reason, and a missing one raises: a claim without a clock has no
-- honest answer about who owns the row.
--
-- The budget and the fence are separate things and both belong to the claim. attempts counts leases taken,
-- is raised by the claim rather than by the failure, and is capped by the CHECK in 001.sql; the service
-- passes the ceiling it wants inside that cap, so a retry policy is configuration and not a schema change.
-- generation is the fence: every claim advances it, and finish, renew and fail only act on the generation
-- the claim returned. A worker that stalls past its deadline and comes back is therefore refused even when
-- it is the same worker that took the lease, because the row it would be acking is not the row it was given.
-- One claim therefore owns exactly one attempt of one message, which is what lets a lease be a deadline
-- rather than a lock somebody has to remember to release.
--
-- A message leaves rotation in exactly two ways: fail_delivery records an outcome that spent the budget, and
-- retire_delivery closes rows that spent the budget without ever recording one -- the crash case, where a
-- lease lapsed and nobody was left holding a fence. auth.issue_code quarantines undelivered mail the same way
-- when a resend supersedes the code it carried, and advances the generation while it does, so an in-flight
-- send of a withdrawn code is refused rather than silently acknowledged. Releasing a quarantined row is an
-- operator decision with its own evidence and its own number; aging delivered rows out is the sweep's.

SET search_path = pg_catalog;

-- Take one bounded batch of due messages and put a deadline on each.
--
-- Rows under an unexpired lease are simply absent: a live lease is somebody else's answer to the same
-- question, and a worker that wants it must wait for the deadline rather than take it. Rows whose lease has
-- passed are claimable again, which is the whole recovery path for a worker that died holding one.
--
-- ORDER BY available_at, seq is the order auth_outbox_pending stores, so the batch is a walk down the
-- index rather than a sort, and the second key is what makes two concurrent workers pick different rows
-- instead of racing to the front of the queue. FOR UPDATE SKIP LOCKED is what keeps a busy queue moving: a
-- contended row is passed over, not waited on, and it is due for the next pass.
--
-- The row comes back with the fence already advanced. attempts and generation are the post-increment
-- values, so the caller has in one round trip both the payload and the only pair of numbers that will let
-- it finish. An empty result is not a failure; it means nothing is due.
CREATE FUNCTION auth.claim_delivery (p_now bigint, p_lease_seconds integer, p_max_attempts smallint,
                                     p_limit smallint)
RETURNS TABLE (seq bigint, event_id text, account_id text, kind text, payload bytea,
              attempts bigint, generation bigint)
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF p_now IS NULL OR p_now < 0 THEN
        RAISE EXCEPTION 'claim_delivery needs a clock' USING ERRCODE = '22023';
    END IF;
    IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 1 AND 3600 THEN
        RAISE EXCEPTION 'claim_delivery needs a lease of between one second and one hour' USING ERRCODE = '22023';
    END IF;
    IF p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 16 THEN
        RAISE EXCEPTION 'claim_delivery needs a budget inside the stored ceiling' USING ERRCODE = '22023';
    END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 64 THEN
        RAISE EXCEPTION 'claim_delivery needs a batch of between one and sixty four messages' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    WITH due AS (
        SELECT o.seq
        FROM auth.outbox AS o
        WHERE NOT o.delivered
          AND NOT o.quarantined
          AND o.available_at <= p_now
          AND (o.lease_until IS NULL OR o.lease_until <= p_now)
          AND o.attempts < p_max_attempts
        ORDER BY o.available_at, o.seq
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    )
    UPDATE auth.outbox AS o
    SET attempts = o.attempts + 1,
        generation = o.generation + 1,
        lease_until = p_now + p_lease_seconds
    FROM due
    WHERE o.seq = due.seq
    RETURNING o.seq, o.event_id, o.account_id, o.kind, o.payload, o.attempts, o.generation;
END;
$$;

-- Push a live deadline out, for a sink that is slow rather than wrong.
--
-- Renewing is the difference between one message and two: a worker that is still waiting on a provider when
-- its lease expires can keep the row instead of having it handed to a second worker that sends a duplicate.
-- It cannot change what it was given, so generation is not touched and a renew never moves a row that was
-- already re-claimed. A deadline that has passed is not extendable -- between the lapse and the renew a
-- claimant may have taken the row, and the queue cannot tell that apart from a worker that was merely slow.
CREATE FUNCTION auth.renew_delivery (p_seq bigint, p_generation bigint, p_now bigint,
                                     p_lease_seconds integer)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF p_seq IS NULL OR p_generation IS NULL OR p_now IS NULL OR p_now < 0 THEN
        RAISE EXCEPTION 'renew_delivery needs a message, its fence and a clock' USING ERRCODE = '22023';
    END IF;
    IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 1 AND 3600 THEN
        RAISE EXCEPTION 'renew_delivery needs a lease of between one second and one hour' USING ERRCODE = '22023';
    END IF;

    UPDATE auth.outbox AS o
    SET lease_until = p_now + p_lease_seconds
    WHERE o.seq = p_seq
      AND o.generation = p_generation
      AND NOT o.delivered
      AND NOT o.quarantined
      AND o.lease_until IS NOT NULL
      AND o.lease_until > p_now;

    RETURN FOUND;
END;
$$;

-- Record that the sink accepted the message, once.
--
-- The deadline is checked rather than trusted: an acknowledgement that arrives after the lease lapsed is
-- refused, because in the meantime the row may have been re-claimed and sending twice is the failure this
-- queue is allowed to have but not the one it is allowed to hide. false is the answer for a message this
-- worker no longer owns, and the caller treats it as "my result is void", not as an error to retry, since
-- whoever holds the row now will settle it.
CREATE FUNCTION auth.finish_delivery (p_seq bigint, p_generation bigint, p_now bigint)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF p_seq IS NULL OR p_generation IS NULL OR p_now IS NULL OR p_now < 0 THEN
        RAISE EXCEPTION 'finish_delivery needs a message, its fence and a clock' USING ERRCODE = '22023';
    END IF;

    UPDATE auth.outbox AS o
    SET delivered = true,
        delivered_at = p_now,
        lease_until = NULL
    WHERE o.seq = p_seq
      AND o.generation = p_generation
      AND NOT o.delivered
      AND NOT o.quarantined
      AND o.lease_until IS NOT NULL
      AND o.lease_until > p_now;

    RETURN FOUND;
END;
$$;

-- Record one failed send, and say what became of the message: retry, quarantined or stale.
--
-- One failure counts once. The fence is the same generation the claim returned and the deadline still has to
-- be live, so a superseded worker cannot push back the retry of a message it no longer owns, cannot quarantine
-- it, and cannot do either twice. The wait doubles from the base the caller supplies -- the attempt this
-- failure belongs to has already been counted, so the first retry waits p_backoff_seconds and the next twice
-- that -- and the doubling is clamped, because a code that goes out after its own expiry is worse than a
-- queue that backs off early.
--
-- The budget, not the attempt count, decides quarantine: at p_max_attempts the message leaves rotation and
-- quarantined marks it, so an endpoint that is down for a day cannot turn one sign-in into an unbounded
-- number of provider calls. available_at still moves, which keeps a quarantined row's last known time
-- honest even though nothing will claim it again here.
CREATE FUNCTION auth.fail_delivery (p_seq bigint, p_generation bigint, p_now bigint,
                                    p_max_attempts smallint, p_backoff_seconds integer,
                                    p_backoff_ceiling integer)
RETURNS text
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_attempts bigint;
    v_spent    boolean;
    v_delay    bigint;
BEGIN
    IF p_seq IS NULL OR p_generation IS NULL OR p_now IS NULL OR p_now < 0 THEN
        RAISE EXCEPTION 'fail_delivery needs a message, its fence and a clock' USING ERRCODE = '22023';
    END IF;
    IF p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 16 THEN
        RAISE EXCEPTION 'fail_delivery needs a budget inside the stored ceiling' USING ERRCODE = '22023';
    END IF;
    IF p_backoff_seconds IS NULL OR p_backoff_seconds NOT BETWEEN 1 AND 3600
       OR p_backoff_ceiling IS NULL OR p_backoff_ceiling NOT BETWEEN p_backoff_seconds AND 86400 THEN
        RAISE EXCEPTION 'fail_delivery needs a bounded backoff' USING ERRCODE = '22023';
    END IF;

    SELECT o.attempts INTO v_attempts
    FROM auth.outbox AS o
    WHERE o.seq = p_seq
      AND o.generation = p_generation
      AND NOT o.delivered
      AND NOT o.quarantined
      AND o.lease_until IS NOT NULL
      AND o.lease_until > p_now
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN 'stale';
    END IF;

    v_spent := v_attempts >= p_max_attempts::bigint;
    v_delay := CASE WHEN v_spent THEN 0
                    ELSE LEAST(p_backoff_seconds::bigint
                                << GREATEST(LEAST(v_attempts - 1, 30), 0)::integer,
                                p_backoff_ceiling::bigint)
               END;

    UPDATE auth.outbox AS o
    SET quarantined = v_spent,
        available_at = p_now + v_delay,
        lease_until = NULL
    WHERE o.seq = p_seq;

    RETURN CASE WHEN v_spent THEN 'quarantined' ELSE 'retry' END;
END;
$$;

-- Close messages that spent their budget without an outcome, in a bounded batch, and return how many.
--
-- fail_delivery quarantines the row a worker is holding, but a worker that dies mid-send holds nothing by the
-- time the lease lapses, and a message that has already reached its ceiling is not claimable again, so
-- without this sweep such a row would sit pending forever behind a predicate nobody matches. It is the same
-- decision the failure path makes, taken from the queue instead of from the worker, and it is also what
-- catches a ceiling the service lowered underneath rows already in flight.
--
-- Rows under a live lease are left alone even when they are over budget, because somebody does hold them and
-- their own fail or finish will settle it. LIMIT bounds the batch the same way a claim does, so a queue that
-- has been sitting on a provider outage is closed over several passes rather than in one long lock.
CREATE FUNCTION auth.retire_delivery (p_now bigint, p_max_attempts smallint, p_limit smallint)
RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_closed integer;
BEGIN
    IF p_now IS NULL OR p_now < 0 THEN
        RAISE EXCEPTION 'retire_delivery needs a clock' USING ERRCODE = '22023';
    END IF;
    IF p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 16 THEN
        RAISE EXCEPTION 'retire_delivery needs a budget inside the stored ceiling' USING ERRCODE = '22023';
    END IF;
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 64 THEN
        RAISE EXCEPTION 'retire_delivery needs a batch of between one and sixty four messages' USING ERRCODE = '22023';
    END IF;

    UPDATE auth.outbox AS o
    SET quarantined = true,
        lease_until = NULL
    FROM (
        SELECT s.seq
        FROM auth.outbox AS s
        WHERE NOT s.delivered
          AND NOT s.quarantined
          AND s.attempts >= p_max_attempts::bigint
          AND (s.lease_until IS NULL OR s.lease_until <= p_now)
        ORDER BY s.seq
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    ) AS spent
    WHERE o.seq = spent.seq;

    GET DIAGNOSTICS v_closed = ROW_COUNT;
    RETURN v_closed;
END;
$$;
