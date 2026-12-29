-- Compatibility evidence for readiness checks. Version 3 is the third reviewed Critical
-- migration. Pinning both columns is the declarative substitute for an immutability
-- trigger, which the Critical profile forbids, and the API role is granted SELECT only.
CREATE TABLE hp.capabilities (
    name    text   PRIMARY KEY,
    version bigint NOT NULL,
    CONSTRAINT capabilities_critical CHECK (name = 'critical'),
    CONSTRAINT capabilities_reviewed_version CHECK (version = 3)
);

INSERT INTO hp.capabilities (name, version) VALUES ('critical', 3);
