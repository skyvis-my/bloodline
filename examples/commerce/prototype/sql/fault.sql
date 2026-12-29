-- Install as the database owner after creating shop and before running checkout.
BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT FROM market.carts WHERE completed) THEN
        RAISE EXCEPTION 'checkout fault fixture requires a fresh database';
    END IF;
END;
$$;

CREATE SEQUENCE market.prototype_checkout_attempts;
GRANT USAGE ON SEQUENCE market.prototype_checkout_attempts TO shop;

CREATE FUNCTION market.inject_prototype_checkout_fault() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    -- The sequence advance survives the checkout transaction's rollback.
    IF nextval('market.prototype_checkout_attempts') = 1 THEN
        RAISE EXCEPTION 'injected checkout outbox failure' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER prototype_checkout_fault BEFORE INSERT ON market.outbox
    FOR EACH ROW WHEN (NEW.kind = 'order.placed')
    EXECUTE FUNCTION market.inject_prototype_checkout_fault();

COMMIT;
