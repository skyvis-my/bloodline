
SET search_path = market, pg_catalog;

CREATE TABLE market.variant_images (
    tenant     text NOT NULL,
    product_id text NOT NULL,
    variant_id text NOT NULL,
    image_id   text NOT NULL,
    PRIMARY KEY (tenant, variant_id, image_id),
    CHECK (btrim(tenant) <> '' AND btrim(product_id) <> '' AND btrim(variant_id) <> ''
        AND btrim(image_id) <> ''),
    CHECK (octet_length(product_id) BETWEEN 1 AND 64 AND octet_length(variant_id) BETWEEN 1 AND 64
        AND octet_length(image_id) BETWEEN 1 AND 64),
    FOREIGN KEY (tenant, variant_id) REFERENCES market.variants(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, product_id, image_id) REFERENCES market.product_images(tenant, product_id, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
        ON DELETE CASCADE
);

CREATE INDEX variant_images_image_idx ON market.variant_images (tenant, product_id, image_id, variant_id);
