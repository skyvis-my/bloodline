-- Bloodline auth add-on: session resolution against account status, and revocation.
--
-- Apply after 001.sql. This file owns no table. 001.sql created auth.sessions, auth.accounts and the two
-- indexes the reads below are shaped around, and 003.sql is the only path that mints a session row. What is
-- here is the read every guarded request takes and the writes that end a login, so the answers a caller may
-- rely on come back from one statement rather than from a sequence of them.
--
-- The clock is passed in, in unix seconds, exactly as 003.sql passes it to the insert and exactly as
-- bloodline/security/session.blood carries expires_at in a signed cookie. It is not a convenience: with no clock
-- argument an expiry test would have to sleep for the session's whole life, and the resolver and the mint
-- could disagree about which of them owns the current time. Every comparison in this file is against p_now,
-- which is why a NULL clock raises rather than being ignored -- under three-valued logic `expires_at <= NULL`
-- is not false but unknown, and an unknown that falls through an ELSE is an expired session reported as
-- live. p_now is guarded for that reason and not for tidiness.
--
-- Nothing here takes a raw session handle. The only way in is its SHA-256, which the service computes over
-- the cookie's own text -- sha256(convert_to(handle,'UTF8')), the spelling 001.sql sized the column CHECK for
-- -- before it opens a statement. A handle passed to these functions would appear in the parameter array of
-- every statement log, slow-query sample and error report the database keeps, which is the one credential the
-- plan says must not reach a log. A dump of auth.sessions therefore yields digests that cannot be replayed as
-- cookies, and a log of this file's calls yields digests too.
--
-- Two kinds of answer, kept apart on purpose. Every refusal a caller can expect is a status, so an invalid
-- login is a value the service maps to a 401 or a 403. Anything else raises, including a malformed parameter,
-- and a raise means the store is unhealthy rather than the login invalid: the service turns it into a service
-- fault and never into a denial, because a fallback verifier behind a database error is the weaker path the
-- plan forbids. No function here chooses a fallback of its own.
--
-- Status is checked, not assumed, and revocation is the durable half. 001.sql makes 'disabled' a pause -- an
-- unrevoked session resolves again the moment the account returns to 'active' -- so a login that must not come
-- back has to be revoked in auth.sessions as well. auth.revoke_account_sessions is that second act, and the
-- rule for using it with the status change is stated at that function.
--
-- As in the other files, every object is qualified, search_path is pinned to pg_catalog so an unqualified
-- name cannot resolve into auth at all, and no grants are declared: provisioning decides which logins reach
-- these tables and which may run these functions.

SET search_path = pg_catalog;

-- Resolve one session for one instant: the plan's "check account status on resolution", in a single call.
--
-- The join is the two point lookups 001.sql sized its keys for -- the sessions primary key on the handle
-- digest, then auth.accounts on its id -- in one statement rather than two. That is the whole reason for
-- writing it as a join. Under read committed each statement takes its own snapshot, so a session read and a
-- status read split across two statements can be answered from two different worlds, and the world in which
-- the disable has not landed yet is the one that reports the login live. One statement, one snapshot, one
-- answer.
--
-- Five statuses, and every one of them except 'ok' carries a NULL payload. A caller that reads the columns
-- without reading the status therefore gets no subject to act on, which is the shape of failure this function
-- should have: an ignored status cannot be mistaken for an authenticated request.
--
--   'absent'   no such session, which is also the answer for a garbage or wrong-length digest. It is
--              deliberately the same answer for a handle that never existed and one this database has
--              forgotten after its retention, because those two are not distinguishable from here and an
--              answer that could tell them apart is a probe.
--   'revoked'  a sign-out, a credential change or an operator ended this login. The row is kept rather than
--              deleted so the refusal stays observable to `auth doctor`, per 001.sql.
--   'disabled' the subject exists and the session was never revoked, and the directory refuses it.
--   'expired'  the clock passed the expiry the cookie already carries.
--   'ok'       live, unrevoked and permitted at p_now. Returns what a Subject and a session read need --
--              the account id, the instant it was proven, the instant it stops, and the CSRF token.
--
-- The order is revocation, then permission, then expiry. A refusal by state is the more specific fact about
-- a login than a clock having passed, and it is the one an operator asks about; a session that was both revoked
-- and aged out reports 'revoked'. Reporting the other would hide the act behind the timer.
--
-- No lock is taken. Resolution runs on every guarded request, so it stays a snapshot read that writes nothing
-- and can be served by a standby, and the guarantee the plan asks for -- after revocation commits, the next
-- lookup must fail -- is a snapshot guarantee, which is what this gives. One request already inside the
-- database when a revoke commits may still complete; a caller that must not permit that takes the account row
-- itself, which is what the 003.sql mint path does.
--
-- Two facts are notably absent. The method that proved this login is not returned, because the session row
-- records a subject and an instant and 001.sql keeps an account's method as the identity it was founded on --
-- once a second method links to the same subject, that column will not necessarily name the one that minted
-- this row, and answering with it would be a guess. A method column belongs on the session in the migration
-- that ships the second method, not before the flow that needs it exists. And the CSRF token is returned
-- rather than compared: 001.sql stores it in the
-- clear because GET /auth/session hands it back, so possession is the proof and the comparison, which the
-- caller has to make in constant time, belongs to the service that reads the header.
CREATE FUNCTION auth.resolve_session(p_handle_digest bytea, p_now bigint)
RETURNS TABLE (status text, account_id text, issued_at bigint, expires_at bigint, csrf text)
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_account text;
    v_issued  bigint;
    v_expires bigint;
    v_csrf    text;
    v_revoked bigint;
    v_state   text;
    v_verdict text;
BEGIN
    IF p_now IS NULL THEN
        RAISE EXCEPTION 'resolve_session needs a clock' USING ERRCODE = '22023';
    END IF;

    SELECT s.account_id, s.issued_at, s.expires_at, s.csrf, s.revoked_at, a.status
      INTO v_account, v_issued, v_expires, v_csrf, v_revoked, v_state
      FROM auth.sessions AS s
      JOIN auth.accounts AS a ON a.id = s.account_id
     WHERE s.handle_digest = p_handle_digest;

    IF NOT FOUND THEN
        RETURN QUERY SELECT 'absent', NULL::text, NULL::bigint, NULL::bigint, NULL::text;
        RETURN;
    END IF;

    IF v_revoked IS NOT NULL THEN
        v_verdict := 'revoked';
    ELSIF v_state IS DISTINCT FROM 'active' THEN
        -- A directory that cannot answer is refused rather than trusted, so the missing row a foreign key
        -- should have made impossible lands here too instead of reading as permission.
        v_verdict := 'disabled';
    ELSIF v_expires <= p_now THEN
        v_verdict := 'expired';
    ELSE
        v_verdict := 'ok';
    END IF;

    IF v_verdict = 'ok' THEN
        RETURN QUERY SELECT v_verdict, v_account, v_issued, v_expires, v_csrf;
    ELSE
        RETURN QUERY SELECT v_verdict, NULL::text, NULL::bigint, NULL::bigint, NULL::text;
    END IF;
END;
$$;

-- End one login. Idempotent, because the caller cannot know whether it already succeeded.
--
-- Three answers, all of them leaving the login dead: 'revoked' means this call ended it, 'already' means a
-- row is here and somebody ended it before, and 'absent' means there is nothing left to end -- a session the
-- sweep has retired included. The plan's sign-out is a generic success whatever the answer, and the reason to
-- keep the three apart is the bounded outcome code it asks the service to record, not the response body. A
-- sign-out that has to be replayable cannot learn anything useful from 'absent', so the distinction costs
-- nothing and the test for "after revocation commits, the next lookup must fail" gets a name to assert on.
--
-- revoked_at is written only where it is NULL, so a replayed sign-out keeps the instant and the age the first
-- one recorded rather than pushing the row's retirement back by however long the retry took.
--
-- Possession of the handle is the whole authorisation for this call. There is no actor parameter and no reason
-- column: the handle digest is unguessable and only the principal holding the cookie can name it, and 001.sql
-- put outcomes with the AuditSink a handler declares rather than in a second record of the same act. A caller
-- that revokes on behalf of somebody else -- an operator, or the disable path below -- is a caller that names
-- the account instead.
--
-- One hazard to carry to the caller: 001.sql CHECKs revoked_at >= issued_at, and both instants come from the
-- service clock. A mint stamped from a fast clock and revoked after the clock stepped back raises rather than
-- writing a marker older than the login it ends. That is the CHECK doing its job -- a mis-dated revocation
-- would change when the row is swept -- and it is the same clock the caller passed to 003.sql.
CREATE FUNCTION auth.revoke_session(p_handle_digest bytea, p_now bigint)
RETURNS text
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_found boolean;
BEGIN
    IF p_now IS NULL THEN
        RAISE EXCEPTION 'revoke_session needs a clock' USING ERRCODE = '22023';
    END IF;

    UPDATE auth.sessions AS s
       SET revoked_at = p_now
     WHERE s.handle_digest = p_handle_digest
       AND s.revoked_at IS NULL;
    v_found := FOUND;

    IF v_found THEN
        RETURN 'revoked';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.sessions AS s WHERE s.handle_digest = p_handle_digest) THEN
        RETURN 'already';
    END IF;
    RETURN 'absent';
END;
$$;

-- End every live session one subject holds, and report how many.
--
-- This is what makes a disable survive a re-enable: status alone pauses a login, and withdrawing every session
-- is what leaves nothing to resume. Call it when a credential binding changes as well as when an account is
-- disabled -- the sessions still open are exactly the logins proven against the thing that just stopped being
-- true.
--
-- The ordering rule is the load-bearing part. Update auth.accounts and call this in one transaction. The mint
-- in 003.sql reads the account row FOR UPDATE, so a verification running alongside this transaction either
-- committed first, which means its session is here for this call to find, or it blocks on the row the status
-- change already holds and then reads 'disabled' and mints nothing. Split the two across transactions and that
-- guarantee is only as good as the window between them, which is the window a session minted in slips through
-- -- live again the moment the account is re-enabled, and invisible to whoever decided it should not be.
--
-- No row is locked up front and no read precedes the write: the UPDATE is the lock, and one statement cannot
-- overlook a live row that matches its own predicate. A caller that needs the count to include sessions minted
-- after it started has to hold the account row itself before it calls.
--
-- A NULL or blank account raises. Revoking everything is what a missing predicate would do, and a caller bug
-- must not read as a decision to end every login in the store.
CREATE FUNCTION auth.revoke_account_sessions(p_account_id text, p_now bigint)
RETURNS bigint
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_moved bigint;
BEGIN
    IF p_now IS NULL THEN
        RAISE EXCEPTION 'revoke_account_sessions needs a clock' USING ERRCODE = '22023';
    END IF;
    IF p_account_id IS NULL OR btrim(p_account_id) = '' THEN
        RAISE EXCEPTION 'revoke_account_sessions needs an account' USING ERRCODE = '22023';
    END IF;

    UPDATE auth.sessions AS s
       SET revoked_at = p_now
     WHERE s.account_id = p_account_id
       AND s.revoked_at IS NULL;

    GET DIAGNOSTICS v_moved = ROW_COUNT;
    RETURN v_moved;
END;
$$;

-- No expiry sweep is here. auth.sweep_expired in 007.sql already retires these rows against the same
-- predicate -- a session stops resolving at its own expiry, so revoking it does not give it a second age to
-- measure -- and it does so beside the challenges, the outbox and the buckets in one bounded batch. A second
-- sweep would be a second place to keep the retention window, which is the one number the plan insists is
-- documented rather than compiled in.
--
-- The resolver and the sign-out are entry points for the auth login, together with the table reads 001.sql
-- sized for it. auth.revoke_account_sessions is not: it belongs to the directory transaction that changes
-- status, and it writes every row one subject holds, so it is no more callable by whatever login serves a
-- request than the sweep is.
REVOKE ALL ON FUNCTION auth.resolve_session(bytea, bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION auth.revoke_session(bytea, bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION auth.revoke_account_sessions(text, bigint) FROM PUBLIC;
