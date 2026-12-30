-- Admin notification feed. A notification has to say who it is addressed to before a read can
-- separate the requester's own notices from another admin's, so the feed gains an addressee, a
-- channel, a template, the writer's payload and an update stamp.
--
-- The defaults keep every pre-feed row out of any live feed: 'unaddressed' matches no admin
-- subject and no broadcast, so old notices stay readable by their tenant alone instead of joining
-- the first feed that asks for unaddressed items.
ALTER TABLE market.notifications
    ADD COLUMN recipient text NOT NULL DEFAULT 'unaddressed',
    ADD COLUMN channel text NOT NULL DEFAULT 'feed',
    ADD COLUMN template text NOT NULL DEFAULT 'admin-ui',
    ADD COLUMN payload jsonb NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

ALTER TABLE market.notifications
    ADD CONSTRAINT notifications_recipient_bound
        CHECK (recipient = '' OR octet_length(recipient) BETWEEN 1 AND 190),
    ADD CONSTRAINT notifications_channel_bound
        CHECK (btrim(channel) <> '' AND octet_length(channel) <= 64),
    ADD CONSTRAINT notifications_template_bound
        CHECK (btrim(template) <> '' AND octet_length(template) <= 128),
    ADD CONSTRAINT notifications_payload_object
        CHECK (jsonb_typeof(payload) = 'object');

-- A feed read answers from one addressee's rows, and a broadcast is its own addressee, so the
-- pair is the leading pair of the lookup. The older index still carries a tenant-wide read.
CREATE INDEX notifications_feed_idx ON market.notifications
    (tenant, recipient, created_at DESC, id DESC) WHERE channel = 'feed';
