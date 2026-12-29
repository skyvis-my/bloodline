DO $$
DECLARE
    original_expiry timestamptz;
BEGIN
    IF controls.propose('t', 'm', 'exp1', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'First expiry proposal must succeed';
    END IF;
    UPDATE controls.requests SET expires_at = clock_timestamp() - interval '1 minute'
    WHERE tenant = 't' AND request_id = 'exp1';
    IF controls.approve('t', 'c', 'exp1') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Approval after expiry must be denied';
    END IF;

    IF controls.propose('t', 'm', 'exp2', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Second expiry proposal must succeed';
    END IF;
    SELECT expires_at INTO STRICT original_expiry FROM controls.requests
    WHERE tenant = 't' AND request_id = 'exp2';
    IF controls.approve('t', 'c', 'exp2') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Approval before expiry must succeed';
    END IF;
    IF (SELECT expires_at FROM controls.requests WHERE tenant = 't' AND request_id = 'exp2')
        IS DISTINCT FROM original_expiry THEN
        RAISE EXCEPTION 'Approval must preserve the original expiry';
    END IF;
    UPDATE controls.requests SET expires_at = clock_timestamp() - interval '1 minute'
    WHERE tenant = 't' AND request_id = 'exp2';
    IF controls.consume('t', 'm', 'exp2', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Consumption after expiry must be denied';
    END IF;
END;
$$;
