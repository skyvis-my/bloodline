ALTER TABLE market.products ADD COLUMN shipping_profile_id text, ADD COLUMN draft_options jsonb,
    ADD FOREIGN KEY (tenant,shipping_profile_id) REFERENCES market.shipping_profiles(tenant,id);
