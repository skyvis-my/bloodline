
SET search_path = market, pg_catalog;

ALTER TABLE market.transfers
    ADD COLUMN to_email text,
    ADD COLUMN notes jsonb NOT NULL DEFAULT '{}',
    ADD CHECK (to_email IS NULL OR (position('@' IN to_email) > 1 AND octet_length(to_email) <= 254
        AND to_email !~ '[[:space:]]')),
    ADD CHECK (jsonb_typeof(notes) = 'object' AND octet_length(notes::text) <= 2048);
