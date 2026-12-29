-- Install as the database owner after creating shop and before the payment trial.
BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT FROM market.payment_captures) THEN
        RAISE EXCEPTION 'payment fault fixture requires a fresh database';
    END IF;
END;
$$;

CREATE SEQUENCE market.prototype_payment_attempts;
GRANT USAGE ON SEQUENCE market.prototype_payment_attempts TO shop;

CREATE FUNCTION market.inject_prototype_payment_fault() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    -- The first capture write rolls back, while the sequence allows a same-key retry.
    IF nextval('market.prototype_payment_attempts') = 1 THEN
        RAISE EXCEPTION 'injected payment capture failure' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER prototype_payment_fault AFTER INSERT ON market.payment_captures
    FOR EACH ROW EXECUTE FUNCTION market.inject_prototype_payment_fault();

COMMIT;
