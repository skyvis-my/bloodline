CREATE TABLE market.service_zones (
    tenant text NOT NULL,
    set_id text NOT NULL,
    id text NOT NULL,
    name text NOT NULL CHECK (btrim(name) <> '' AND octet_length(name) <= 512),
    country text NOT NULL CHECK (country COLLATE "C" ~ '^[a-z]{2}\Z'),
    PRIMARY KEY (tenant,set_id,id),
    FOREIGN KEY (tenant,set_id) REFERENCES market.warehouse(tenant,id) ON DELETE CASCADE
);
