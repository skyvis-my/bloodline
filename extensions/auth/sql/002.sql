-- Serialize issuance and consumption on the same account row. Payload is
-- encrypted by the caller. Unknown and disabled accounts create no mail.
--
-- The account row is the lock. The directory read takes it FOR UPDATE, so two
-- concurrent requests for one address issue in turn rather than racing the
-- partial unique index: the loser blocks, then finds the winner's row already
-- issued and supersedes it, which is what keeps one live code and two queue rows
-- instead of two live codes and a failed insert. consume_code takes the same lock
-- in the same order, so an issuance cannot slip between a verification reading
-- the live challenge and spending it.
--
-- Returns the new challenge's seq, or NULL when nothing was issued. The response
-- stays a generic 202 either way; the value is for the handler's bounded outcome
-- logging and to name the row this call posts to auth.outbox.
--
-- p_ttl is the caller's, for the reason consume_code takes its session expiry: the
-- service binds the digest to a window it chose, and a lifetime change is a
-- configuration change rather than a migration. The bound refuses a ttl that would
-- issue a code nobody can age out of.
--
-- Superseding quarantines the undelivered mail for the codes it replaces, so a
-- recipient is not left holding two live codes in two inbox reads. That is a claim
-- on the dispatch side, which is not this file: 001.sql forbids delivered and
-- quarantined together, so a worker holding a lease on a row this call quarantines
-- has to abandon it rather than acknowledge it.
--
-- Nothing after the account lock is a separate decision: a duplicate event id, a
-- short mac or an over-wide payload aborts the whole call through the constraints
-- in 001.sql, and the caller's rollback then leaves no challenge and no queue row.
-- Send mail after that commit, never inside this transaction, or the account lock
-- is held for the round trip to the sink.
CREATE FUNCTION auth.issue_code(p_email text, p_mac bytea, p_event text,
    p_payload bytea, p_now bigint, p_ttl bigint DEFAULT 300) RETURNS bigint
LANGUAGE plpgsql STRICT SET search_path = pg_catalog AS $$
DECLARE
    subject text;
    v_seq bigint;
BEGIN
    IF p_ttl NOT BETWEEN 30 AND 3600 THEN
        RAISE EXCEPTION 'issue_code needs a ttl between 30 and 3600 seconds'
            USING ERRCODE = '22023';
    END IF;
    SELECT id INTO subject FROM auth.accounts
      WHERE method = 'email' AND identifier = p_email AND status = 'active'
      FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    -- greatest(): a clock that stepped backwards would otherwise violate the
    -- settled_at >= issued_at rule and fail the request outright. The row closes
    -- at the instant it opened, which is the truest statement a stale clock allows.
    UPDATE auth.challenges SET state = 'superseded',
        settled_at = greatest(p_now, issued_at)
      WHERE account_id = subject AND purpose = 'sign-in' AND state = 'issued';
    UPDATE auth.outbox SET quarantined = true, generation = generation + 1
      WHERE account_id = subject AND kind = 'email-code' AND NOT delivered AND NOT quarantined;
    INSERT INTO auth.challenges(account_id, purpose, code_mac, issued_at, expires_at)
      VALUES (subject, 'sign-in', p_mac, p_now, p_now + p_ttl)
      RETURNING challenges.seq INTO v_seq;
    INSERT INTO auth.outbox(event_id, account_id, kind, payload, available_at)
      VALUES (p_event, subject, 'email-code', p_payload, p_now);
    RETURN v_seq;
END
$$;
