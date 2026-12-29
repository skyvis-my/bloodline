-- Existing bodyless commands keep the empty descriptor.
ALTER TABLE hp.receipts ADD COLUMN semantic text NOT NULL DEFAULT '';
ALTER TABLE hp.audit ADD COLUMN semantic text NOT NULL DEFAULT '';
ALTER TABLE hp.outbox ADD COLUMN semantic text NOT NULL DEFAULT '';

-- Provisioning owns enabled. The API role only needs column-level update
-- permission on lock_token for the Borm locking read.
CREATE TABLE hp.grants (
    tenant      text    NOT NULL,
    subject     text    NOT NULL,
    resource    text    NOT NULL,
    permission  text    NOT NULL,
    enabled     boolean NOT NULL DEFAULT false,
    lock_token  bigint  NOT NULL DEFAULT 0 CHECK (lock_token >= 0),
    recorded_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, subject, resource, permission),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(resource) <> ''
        AND btrim(permission) <> '' AND length(permission) BETWEEN 1 AND 64)
);

CREATE TABLE hp.enforcement (
    name    text   PRIMARY KEY,
    version bigint NOT NULL,
    CONSTRAINT enforcement_owner CHECK (name = 'enforcement'),
    CONSTRAINT enforcement_version CHECK (version = 4)
);

INSERT INTO hp.enforcement (name, version) VALUES ('enforcement', 4);
