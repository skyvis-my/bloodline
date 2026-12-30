CREATE SEQUENCE critical.retry_attempts;
CREATE SEQUENCE critical.retry_exhausted;
GRANT USAGE ON critical.retry_attempts, critical.retry_exhausted TO shop;
CREATE FUNCTION critical.inject_retry() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.request_key='cart-retry' THEN
        IF nextval('critical.retry_attempts')=1 THEN
            RAISE EXCEPTION 'qualification serialization failure' USING ERRCODE='40001';
        END IF;
    ELSIF NEW.request_key='retry-exhausted' THEN
        PERFORM nextval('critical.retry_exhausted');
        RAISE EXCEPTION 'qualification deadlock' USING ERRCODE='40P01';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER qualify_retry AFTER INSERT ON critical.commands
    FOR EACH ROW EXECUTE FUNCTION critical.inject_retry();
