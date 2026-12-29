-- Bounded retention cleanup for the sessions and the challenge history that sql/001.sql created, and for
-- the mail 006.sql delivers. It adds no table, column, trigger or CHECK, so the schema marker stays
-- 'bloodline-auth/1' and an app that never calls this function keeps every row it has ever written.
--
-- Throttle buckets are not here. 005.sql owns them in auth.prune_limits, with the argument for why a
-- bucket past its window is invisible to the next decision; a second predicate over the same rows would be
-- the second place to keep a retention number that 004.sql names as the thing to avoid. A caller that
-- wants one scheduled sweep runs both, in either order, and neither waits on the other's rows.
--
-- One call deletes at most p_batch rows from each of the three sources, which fixes the write set, the row
-- locks held and the WAL a call can produce before it ever runs. Retention is therefore a loop the caller
-- owns: repeat until every count is zero. The ceiling on p_batch is the 2000 005.sql publishes for the
-- buckets, so one operator setting bounds both sweeps, and it bounds writes only -- each arm was measured
-- index-backed and sort-free well past it. FOR UPDATE SKIP LOCKED is what keeps the sweep off the sign-in
-- path: a row a concurrent request holds is left for the next tick rather than queued behind, so cleanup
-- can never become the tail a sign-out waits on, and two sweeps run together without colliding.
--
-- A bound on the rows deleted is worth nothing if finding them reads the table. Each arm therefore orders
-- on the instant a row stopped mattering, which is the leading column of an index whose predicate already
-- excludes live rows, so a batch is a prefix of that index and a real batch was measured sort-free at the
-- ceiling below. An idle run stays inside the same index too -- a descent where the bound itself is the
-- index qualifier, a probe where the estimate collapses to nothing -- rather than the sequential scan and
-- external sort an unordered or misordered predicate falls into on a table this size. 001 built this path
-- for sessions; challenges and outbox only had orderings by queue position, so the two partial indexes
-- below are this file's read paths.
--
-- p_now is unix seconds like every compared instant in this schema, and is passed rather than read from the
-- server. The verifier decides liveness against the clock the service injected; a sweep that asked the
-- database instead would disagree with it about which rows are dead by however far the two hosts drift, and
-- no test could pin the boundary.
--
-- p_grace is how long a row stays past the point where it can no longer affect a request. It is not slack.
-- It is the window in which a revocation stays observable to `auth doctor`, an incident review can still
-- read a code's failed attempts, and a backup restored from before the deletion can still be checked against
-- the tombstone it contains. Zero makes a row vanish at the instant it dies. The ceiling exists so a
-- mistyped window cannot quietly turn cleanup into a no-op that leaves the table growing.
--
-- Nothing swept here is what enforces expiry or revocation: resolution denies a row on its own values, and
-- a row this sweep has not reached yet is already denied. Absence is hygiene, never the check.

-- Each leads with the instant its row stopped mattering and carries the key, so a bounded batch is a prefix
-- and an empty result is a descent. Both are partial over exactly the rows the sweep may remove, which keeps
-- them small as the sweep works and keeps a live row out of them entirely. IF NOT EXISTS is the escape hatch
-- for a populated database, where a plain CREATE INDEX would take an ACCESS EXCLUSIVE lock on the table it
-- is meant to protect: create these with CONCURRENTLY first and the migration then adds nothing.
CREATE INDEX IF NOT EXISTS auth_challenge_prune ON auth.challenges (settled_at, seq) WHERE state <> 'issued';
CREATE INDEX IF NOT EXISTS auth_outbox_prune    ON auth.outbox (delivered_at, seq)       WHERE delivered;

CREATE FUNCTION auth.sweep_expired(p_now bigint, p_grace bigint, p_batch integer)
RETURNS TABLE (source text, removed bigint)
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_horizon bigint;
    v_removed bigint;
BEGIN
    -- Guards rather than STRICT: a caller that lost its clock would otherwise get an empty result, and an
    -- empty result is indistinguishable from a database with nothing to sweep.
    IF p_now IS NULL OR p_grace IS NULL OR p_batch IS NULL THEN
        RAISE EXCEPTION 'sweep_expired needs a clock, a retention window and a batch size'
            USING ERRCODE = '22023';
    END IF;
    IF p_batch NOT BETWEEN 1 AND 2000 THEN
        RAISE EXCEPTION 'sweep_expired needs a batch between 1 and 2000 rows' USING ERRCODE = '22023';
    END IF;
    IF p_grace NOT BETWEEN 0 AND 31536000 THEN
        RAISE EXCEPTION 'sweep_expired needs a retention window between 0 and 365 days'
            USING ERRCODE = '22023';
    END IF;

    v_horizon := p_now - p_grace;

    -- A session stops resolving at its own expiry, so one predicate covers both ways it dies: 004.sql stamps
    -- revoked_at without moving the expiry, and the row leaves with the rest once that expiry passes. Leaving
    -- a revoked row until then is what keeps a restore of an older backup from handing a logged-out
    -- credential back with nothing on disk left to show it was revoked. Ordered on the index 001.sql sized
    -- for exactly this batch.
    DELETE FROM auth.sessions AS s
      USING (SELECT k.handle_digest
               FROM auth.sessions AS k
              WHERE k.expires_at <= v_horizon
              ORDER BY k.expires_at, k.handle_digest
               LIMIT p_batch
               FOR UPDATE SKIP LOCKED) AS due
      WHERE s.handle_digest = due.handle_digest;
    GET DIAGNOSTICS v_removed = ROW_COUNT;
    RETURN QUERY SELECT 'session', v_removed;

    -- History only. A refused code, a resend and a redemption all move the issued row out of 'issued' with
    -- settled_at stamped, in 002.sql and 003.sql, which is what makes it forgettable here and frees the live
    -- slot for the next code. A subject who never returns leaves its expired issued row standing, and that
    -- residual is bounded by one row per account and purpose because the live index permits no second one --
    -- it does not grow with traffic. The CHECK tying settled_at to state is what makes the comparison total,
    -- so no issued row is reached by a NULL and quietly skipped.
    DELETE FROM auth.challenges AS c
      USING (SELECT k.seq
               FROM auth.challenges AS k
              WHERE k.state <> 'issued' AND k.settled_at <= v_horizon
              ORDER BY k.settled_at, k.seq
               LIMIT p_batch
               FOR UPDATE SKIP LOCKED) AS due
      WHERE c.seq = due.seq;
    GET DIAGNOSTICS v_removed = ROW_COUNT;
    RETURN QUERY SELECT 'challenge', v_removed;

    -- Accepted mail only. 001.sql refuses delivered_at without delivered, and delivered together with
    -- quarantined, so a row still pending, leased or held for a human cannot satisfy this predicate; the
    -- delivered term is written out anyway because the index is partial over it and the planner should not
    -- be asked to infer that from a CHECK. 006.sql turns an exhausted row into a quarantined one, which is
    -- evidence an operator releases or discards, and deleting mail nobody accepted would turn a delivery
    -- failure into a lost message.
    DELETE FROM auth.outbox AS o
      USING (SELECT k.seq
               FROM auth.outbox AS k
              WHERE k.delivered AND k.delivered_at <= v_horizon
              ORDER BY k.delivered_at, k.seq
               LIMIT p_batch
               FOR UPDATE SKIP LOCKED) AS due
      WHERE o.seq = due.seq;
    GET DIAGNOSTICS v_removed = ROW_COUNT;
    RETURN QUERY SELECT 'outbox', v_removed;
END;
$$;

-- auth.accounts is never swept. A subject row is what every foreign key here points at and what the
-- application authorises against, so retiring one is an application decision, and 001.sql keeps a subject
-- disabled rather than deleted for the same reason. Because no batch removes an account, no batch here can
-- orphan a row or trip a restrict.
--
-- The counts are the record: a run is auditable from what it returns, so an operator does not have to keep
-- the rows it removed to answer how much retention moved.
REVOKE ALL ON FUNCTION auth.sweep_expired(bigint, bigint, integer) FROM PUBLIC;
