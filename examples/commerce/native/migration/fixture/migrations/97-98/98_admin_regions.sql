ALTER TABLE market.regions ADD COLUMN automatic_taxes boolean NOT NULL DEFAULT true;
CREATE TABLE market.region_countries (
    tenant text NOT NULL,
    region_id text NOT NULL,
    code text NOT NULL CHECK(code COLLATE "C" ~ '^[a-z]{2}$'),
    PRIMARY KEY(tenant,code),
    FOREIGN KEY(tenant,region_id) REFERENCES market.regions(tenant,id) ON DELETE CASCADE
);
CREATE INDEX region_country_lookup ON market.region_countries(tenant,region_id);
CREATE VIEW market.admin_regions AS
SELECT r.tenant,r.id,r.name,r.currency AS currency_code,r.created_at,r.automatic_taxes,
    (to_jsonb(r)-'tenant')||jsonb_build_object('currency_code',r.currency,
      'countries',coalesce((SELECT jsonb_agg(jsonb_build_object('iso_2',c.code) ORDER BY c.code)
         FROM market.region_countries c WHERE c.tenant=r.tenant AND c.region_id=r.id),'[]'::jsonb),
      'payment_providers',sr.document->'payment_providers') AS document
FROM market.regions r JOIN market.store_regions sr ON sr.tenant=r.tenant AND sr.id=r.id;

CREATE FUNCTION market.remove_region_preference() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  DELETE FROM market.tax_preferences WHERE tenant=OLD.tenant AND attribute='region_id' AND value=OLD.id;
  RETURN OLD;
END
$$;
CREATE TRIGGER region_preference_cleanup AFTER DELETE ON market.regions
FOR EACH ROW EXECUTE FUNCTION market.remove_region_preference();
