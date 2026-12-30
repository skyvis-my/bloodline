ALTER TABLE market.variant_inventory
    DROP CONSTRAINT variant_inventory_required_quantity_check,
    ALTER COLUMN required_quantity TYPE numeric,
    ADD CHECK (required_quantity>0 AND required_quantity<=1000000000 AND scale(required_quantity)<=9);
ALTER TABLE market.stock_levels
    ALTER COLUMN available TYPE numeric,
    ALTER COLUMN reserved TYPE numeric,
    ADD CHECK (scale(available)<=9 AND scale(reserved)<=9);
ALTER TABLE market.products ADD COLUMN unit_of_measure text
    CHECK (octet_length(unit_of_measure) BETWEEN 1 AND 64);

CREATE FUNCTION market.stock_count(value jsonb) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN jsonb_typeof(value)='number' THEN
        CASE WHEN value::numeric BETWEEN 0 AND 1000000000 AND scale(value::numeric)<=9
             THEN value::numeric END END
$$;

CREATE FUNCTION market.stock_count(value text) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
    SELECT market.stock_count(
        CASE WHEN value ~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,9})?$' THEN value::jsonb END)
$$;
