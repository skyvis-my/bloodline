ALTER TABLE market.channels ADD COLUMN description text
    CHECK (description IS NULL OR octet_length(description) <= 4096);
ALTER TABLE market.channels ADD COLUMN is_disabled boolean NOT NULL DEFAULT false;
ALTER TABLE market.channels ADD COLUMN updated_at timestamp with time zone
    NOT NULL DEFAULT CURRENT_TIMESTAMP;
ALTER TABLE market.channels ADD COLUMN deleted_at timestamp with time zone;
