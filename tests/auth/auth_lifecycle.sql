BEGIN;
DO $$
DECLARE
    who text := '0123456789abcdef';
    email text := 'Member@example.com';
    mac bytea := decode(repeat('ab', 32), 'hex');
    handle bytea := decode(repeat('cd', 32), 'hex');
    csrf text := repeat('1', 64);
BEGIN
    INSERT INTO auth.accounts(id, method, identifier) VALUES (who, 'email', email);
    ASSERT (SELECT allowed FROM auth.take_limit('request', who, 100, 1, 30));
    ASSERT NOT (SELECT allowed FROM auth.take_limit('request', who, 129, 1, 30));
    ASSERT (SELECT allowed FROM auth.take_limit('request', who, 130, 1, 30));
    PERFORM auth.issue_code(email, handle, repeat('a', 32), mac, 100);
    PERFORM auth.issue_code(email, mac, repeat('b', 32), mac, 101);
    ASSERT (SELECT count(*) FROM auth.outbox WHERE NOT quarantined AND account_id = who) = 1;
    ASSERT auth.consume_code(email, handle, handle, csrf, 102, 200) IS NULL;
    ASSERT (SELECT attempts FROM auth.challenges WHERE account_id = who AND state = 'issued') = 1;
    BEGIN
        PERFORM auth.consume_code(email, mac, handle, csrf, 103, 103);
        RAISE EXCEPTION 'Invalid session expiry committed';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    ASSERT auth.consume_code(email, mac, handle, csrf, 104, 200) = who;
    ASSERT auth.consume_code(email, mac, handle, csrf, 105, 200) IS NULL;
    ASSERT (SELECT count(*) FROM auth.sessions WHERE account_id = who) = 1;
    ASSERT (SELECT status FROM auth.resolve_session(handle, 105)) = 'ok';
    ASSERT auth.revoke_session(handle, 106) = 'revoked';
    ASSERT (SELECT status FROM auth.resolve_session(handle, 107)) = 'revoked';
    PERFORM auth.issue_code(email, mac, repeat('c', 32), mac, 201);
    ASSERT auth.consume_code(email, mac, handle, csrf, 501, 600) IS NULL;
END
$$;
ROLLBACK;
