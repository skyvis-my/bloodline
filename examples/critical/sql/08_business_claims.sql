CREATE TABLE hp.business_claims (
    tenant text NOT NULL,
    operation text NOT NULL,
    resource text NOT NULL,
    business_id text NOT NULL,
    PRIMARY KEY (tenant, operation, resource, business_id)
);
