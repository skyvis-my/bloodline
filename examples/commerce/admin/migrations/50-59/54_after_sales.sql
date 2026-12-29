ALTER TABLE market.claims
    ADD COLUMN status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','requested','withdrawn','cancelled')),
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version > 0);
ALTER TABLE market.exchanges
    ADD COLUMN status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','requested','withdrawn','cancelled')),
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version > 0);
