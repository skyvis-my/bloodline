
SET search_path = market, pg_catalog;

-- Medusa shipping option types are served from market.shippingtypes. The label
-- reuses the existing name column because promotion rule attribute labels read it.
ALTER TABLE market.shippingtypes
    ADD COLUMN code text,
    ADD COLUMN description text,
    ALTER COLUMN kind SET DEFAULT 'delivery';

UPDATE market.shippingtypes SET code = id WHERE code IS NULL;

ALTER TABLE market.shippingtypes
    ALTER COLUMN code SET NOT NULL,
    ADD CONSTRAINT shippingtypes_code_shape
        CHECK (btrim(code) <> '' AND octet_length(code) BETWEEN 1 AND 256),
    ADD CONSTRAINT shippingtypes_description_shape
        CHECK (description IS NULL OR octet_length(description) <= 4096);

CREATE INDEX shippingtypes_code_idx ON market.shippingtypes (tenant, code);
