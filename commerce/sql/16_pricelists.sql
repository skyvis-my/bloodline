-- Price lists for the market schema: a named set of per-product prices a tenant keeps beside the default
-- unit_price on market.products, so one product can carry a different number per list instead of one number per
-- tenant. Apply after 01_catalog.sql, which owns market.products and the (tenant, id) pair an entry prices; the
-- number is this migration's place in the series the schema is growing toward. The search_path is pinned so a
-- stray public schema on the migration login cannot redirect a write, and no grants are declared: provisioning
-- decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per list. id is chosen by the writer, like products.id, so a cart can be pointed at a list by a
-- stable handle rather than a surrogate that changes when the catalog is reloaded. currency belongs to the list
-- and not to the entry: every price below is a minor unit of this one code, which is what lets a price be read
-- without a code per row and stops a list from mixing two monies.
--
-- The width checks restate market.pricelists, which is what files a row through them: the identifier pattern is
-- the handle the module accepts in one path segment, three ASCII lowercase letters is the code it reads, and a
-- name is bounded so a listing that returns every list with its prices stays clear of the response cap. A name
-- is measured in characters where the module counts bytes, which is the loose direction: a write the module
-- accepted is one this table can hold.
CREATE TABLE market.pricelists (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    name       text   NOT NULL,
    currency   text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK (id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'),
    CHECK (btrim(name) <> '' AND length(name) <= 256),
    CHECK (octet_length(currency) = 3
        AND translate(currency, 'abcdefghijklmnopqrstuvwxyz', '') = '')
);

-- One price per product per list. The key is what makes a second entry for the same product a conflict instead
-- of a second price the reader would have to choose between; priority between lists that both price a product
-- is the reader's decision, not a tiebreak hidden in this table. price is a bigint in the minor unit for the
-- same reason products.unit_price is: a quoted line multiplies it by a quantity, and the ceiling is the one
-- market.catalog puts on a unit price, so a listed number is one a product could carry and cannot overflow the
-- signed column. Deleting a list takes its prices with it, which is the only way a price is ever removed; no
-- write here reaches a product, so the reference to products stays and a product with a price filed on it is a
-- product the catalog is still publishing.
CREATE TABLE market.prices (
    tenant       text   NOT NULL,
    pricelist_id text   NOT NULL,
    product_id   text   NOT NULL,
    price        bigint NOT NULL CHECK (price BETWEEN 0 AND 100000000),
    PRIMARY KEY (tenant, pricelist_id, product_id),
    CHECK (btrim(tenant) <> '' AND btrim(pricelist_id) <> ''),
    CHECK (product_id ~ '^[a-z0-9_-]{1,64}$'),
    FOREIGN KEY (tenant, pricelist_id) REFERENCES market.pricelists(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
);

-- The primary key leads with the list, and both reads return a list's prices whole in product order, so the
-- key serves them. The product side needs its own access path: it is what the FK check scans when a product
-- goes away, and what asks which lists price one product.
CREATE INDEX prices_product_idx ON market.prices (tenant, product_id);
