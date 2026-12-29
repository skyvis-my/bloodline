-- Server-derived ownership for scoped bindings. One row pins the single authorized parent of a
-- resource under a model, so the coordinator binds tenant, model, resource and parent instead of
-- accepting a caller-supplied parent. Provisioning owns parent_id; the API role keeps only the
-- column-level lock_token grant used by the Borm locking read, as with hp.grants.
CREATE TABLE hp.resource_parents (
    tenant     text   NOT NULL,
    model      text   NOT NULL,
    resource   text   NOT NULL,
    parent_id  text   NOT NULL,
    lock_token bigint NOT NULL DEFAULT 0 CHECK (lock_token >= 0),
    PRIMARY KEY (tenant, model, resource),
    CHECK (btrim(tenant) <> '' AND btrim(model) <> '' AND btrim(resource) <> ''
        AND btrim(parent_id) <> '')
);
