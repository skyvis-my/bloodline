SET search_path = market, pg_catalog;

-- Marking a collection paid is an attestation: an admin states that money came in, through which
-- provider, and when. The provider used to live only on the session, so a captured payment could
-- not be read back as taken through the provider the operator named, and nothing recorded who
-- attested it. The preceding payment migration already records and validates created_by.
ALTER TABLE market.payment_captures
    ADD COLUMN provider text,
    ADD COLUMN captured_at timestamptz;

-- Every column stays nullable and shape bounded rather than required: captures written by the
-- checkout and the refund surfaces inherit their session's provider and have no admin attesting
-- them, so they keep answering with the hold they were taken on instead of a fabricated statement.
ALTER TABLE market.payment_captures
    ADD CHECK (provider IS NULL OR provider = 'offline'
        OR (provider COLLATE "C" ~ '^pp_[a-z0-9_-]+$' AND octet_length(provider) <= 64)),
    ADD CHECK (captured_at IS NULL OR captured_at >= created_at);
