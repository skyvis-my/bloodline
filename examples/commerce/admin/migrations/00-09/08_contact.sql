
SET search_path = market, pg_catalog;

ALTER TABLE market.carts
    ADD COLUMN email text
        CHECK (email IS NULL OR (btrim(email) <> '' AND octet_length(email) <= 254)),
    ADD COLUMN shipping_address jsonb
        CHECK (shipping_address IS NULL OR (
            jsonb_typeof(shipping_address) = 'object'
            AND COALESCE(shipping_address ->> 'country', '') ~ '^[a-z]{2}$'
        ));
