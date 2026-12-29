-- A normal NULL result must commit so failed attempts remain counted.
-- Errors roll back both the challenge transition and the session insert.
CREATE FUNCTION auth.consume_code(
    p_email text, p_mac bytea, p_digest bytea, p_csrf text,
    p_now bigint, p_expiry bigint, p_attempts bigint DEFAULT 5
) RETURNS text LANGUAGE plpgsql STRICT SET search_path = pg_catalog AS $$
DECLARE
    subject text;
    challenge auth.challenges%ROWTYPE;
BEGIN
    IF p_attempts NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'Invalid attempt limit'; END IF;
    SELECT id INTO subject FROM auth.accounts
      WHERE method = 'email' AND identifier = p_email AND status = 'active'
      FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO challenge FROM auth.challenges
      WHERE account_id = subject AND purpose = 'sign-in' AND state = 'issued'
      FOR UPDATE;
    IF NOT FOUND OR p_now < challenge.issued_at OR p_now >= challenge.expires_at
       OR challenge.attempts >= p_attempts THEN RETURN NULL; END IF;
    IF challenge.code_mac <> p_mac THEN
        UPDATE auth.challenges SET attempts = attempts + 1,
            state = CASE WHEN attempts + 1 >= p_attempts THEN 'voided' ELSE 'issued' END,
            settled_at = CASE WHEN attempts + 1 >= p_attempts THEN p_now END
          WHERE seq = challenge.seq;
        RETURN NULL;
    END IF;
    UPDATE auth.challenges SET state = 'consumed', settled_at = p_now
      WHERE seq = challenge.seq;
    INSERT INTO auth.sessions(handle_digest, account_id, csrf, issued_at, expires_at)
      VALUES (p_digest, subject, p_csrf, p_now, p_expiry);
    RETURN subject;
END
$$;
