ALTER TABLE market.taxonomy
    ADD COLUMN is_internal boolean NOT NULL DEFAULT false CHECK (kind='category' OR NOT is_internal),
    ADD COLUMN handle text;
CREATE UNIQUE INDEX category_handle ON market.taxonomy(tenant,handle) WHERE kind='category';
CREATE INDEX category_children ON market.taxonomy(tenant,parent_id,rank,id)
    WHERE kind='category' AND is_active AND NOT is_internal;

CREATE VIEW market.store_categories AS
SELECT t.tenant,t.id,t.name,t.external_id,t.rank,t.created_at,
    jsonb_build_object('id',t.id,'name',t.name,'description',t.description,
        'rank',t.rank,'is_active',true,'is_internal',false,'handle',t.handle,
        'external_id',t.external_id,'created_at',t.created_at,'updated_at',t.updated_at,
        'parent_id',p.id,'parent_category_id',p.id,
        'parent_category',CASE WHEN p.id IS NOT NULL THEN
            jsonb_build_object('id',p.id,'name',p.name,'handle',p.handle) END,
        'category_children',COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'handle',c.handle)
                             ORDER BY c.rank,c.id)
            FROM market.taxonomy c WHERE c.tenant=t.tenant AND c.parent_id=t.id
                AND c.kind='category' AND c.is_active AND NOT c.is_internal
        ),'[]'::jsonb)) AS document
FROM market.taxonomy t
LEFT JOIN market.taxonomy p ON p.tenant=t.tenant AND p.id=t.parent_id
    AND p.kind='category' AND p.is_active AND NOT p.is_internal
WHERE t.kind='category' AND t.is_active AND NOT t.is_internal;
