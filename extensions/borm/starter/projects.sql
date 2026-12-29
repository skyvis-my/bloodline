CREATE SCHEMA hp;
CREATE TABLE hp.projects (
    tenant text NOT NULL,
    id text NOT NULL,
    title text NOT NULL,
    PRIMARY KEY (tenant, id)
);
