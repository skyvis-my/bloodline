-- Test-only sequence advances survive the transaction they deliberately abort.
CREATE SEQUENCE shop.placements;
CREATE SEQUENCE shop.captures;
GRANT USAGE ON SEQUENCE shop.placements,shop.captures TO shop;
CREATE FUNCTION shop.inject_failure() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF nextval(TG_ARGV[0]::regclass) = 1 THEN RAISE EXCEPTION 'deliberate transaction fault'; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER checkout_fault AFTER INSERT ON public.notification
FOR EACH ROW WHEN (NEW.trigger_type = 'order.placed') EXECUTE FUNCTION shop.inject_failure('shop.placements');
CREATE TRIGGER capture_fault AFTER INSERT ON public.capture
FOR EACH ROW EXECUTE FUNCTION shop.inject_failure('shop.captures');
