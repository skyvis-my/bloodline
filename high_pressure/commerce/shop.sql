-- Commerce extension for the Critical schema. Apply after the four Critical
-- migrations, once commerce/configure.blood has renamed the cart table to hp.carts and
-- the archived flag to completed. Everything is qualified and the search_path is
-- pinned, so a stray public schema on the migration login cannot redirect a write.
-- This extension declares no grants: provisioning decides which logins reach these
-- tables, the same way 04_enforcement.sql leaves hp.grants.enabled to provisioning.

SET search_path = hp, pg_catalog;

ALTER TABLE hp.carts ADD COLUMN email text, ADD COLUMN address jsonb,
    ADD COLUMN shipping boolean NOT NULL DEFAULT false,
    ADD COLUMN payment boolean NOT NULL DEFAULT false;

CREATE TABLE hp.products (
    id         text    PRIMARY KEY,
    title      text    NOT NULL,
    unit_price integer NOT NULL CHECK (unit_price >= 0),
    stock      integer NOT NULL CHECK (stock >= 0)
);

CREATE TABLE hp.lines (
    tenant     text    NOT NULL,
    cart_id    text    NOT NULL,
    product_id text    NOT NULL,
    quantity   integer NOT NULL CHECK (quantity > 0),
    PRIMARY KEY (tenant, cart_id, product_id),
    CHECK (btrim(tenant) <> '' AND btrim(cart_id) <> '' AND btrim(product_id) <> ''),
    FOREIGN KEY (tenant, cart_id) REFERENCES hp.carts(tenant, id),
    FOREIGN KEY (product_id) REFERENCES hp.products(id)
);

CREATE TABLE hp.orders (
    tenant  text    NOT NULL,
    cart_id text    NOT NULL,
    email text NOT NULL,
    address jsonb NOT NULL,
    total   integer NOT NULL,
    items   jsonb   NOT NULL,
    PRIMARY KEY (tenant, cart_id),
    CHECK (btrim(tenant) <> '' AND btrim(cart_id) <> ''),
    FOREIGN KEY (tenant, cart_id) REFERENCES hp.carts(tenant, id)
);

INSERT INTO hp.products (id, title, unit_price, stock) VALUES
    ('mug', 'Mug', 800, 1),
    ('tea', 'Tea', 1200, 1000);

-- Completion is the reservation point. One product row is locked per line, walking
-- product ids in order, so two carts that share stock always take locks in the same
-- sequence and cannot deadlock against each other. The cart row itself is already
-- locked by the UPDATE that fired this trigger, which is what keeps a repeated
-- completion from reserving the same line twice.
CREATE FUNCTION hp.reserve_stock()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    line      hp.lines%ROWTYPE;
    title     text;
    price     integer;
    available integer;
    total     integer := 0;
    items     jsonb := jsonb_build_array();
    sold      boolean := true;
BEGIN
    IF NOT NEW.payment OR NOT NEW.shipping OR NEW.address IS NULL THEN RETURN NULL; END IF;
    FOR line IN
        SELECT * FROM hp.lines AS l
         WHERE l.tenant = NEW.tenant AND l.cart_id = NEW.id
         ORDER BY l.product_id
    LOOP
        -- Locking one row at a time keeps the acquisition order equal to the sort
        -- order no matter which plan the join would have chosen.
        SELECT p.title, p.unit_price, p.stock INTO title, price, available
          FROM hp.products AS p
         WHERE p.id = line.product_id
         FOR UPDATE;

        -- A line with no product row reads back as NULL stock, so it fails here too.
        IF available IS NULL OR available < line.quantity THEN
            sold := false;
            CONTINUE;
        END IF;

        total := total + price * line.quantity;
        items := items || jsonb_build_object(
            'product_id', line.product_id,
            'title', title,
            'unit_price', price,
            'quantity', line.quantity
        );
    END LOOP;

    -- Empty cart, or a line that cannot be covered: cancel the completion before a
    -- single write. Returning NULL from a BEFORE trigger drops the row update, so the
    -- caller sees zero affected rows and stock and orders stay untouched.
    IF NOT sold OR items = '[]'::jsonb THEN
        RETURN NULL;
    END IF;

    UPDATE hp.products AS p
       SET stock = p.stock - s.quantity
      FROM (SELECT (i ->> 'product_id') AS product_id,
                   (i ->> 'quantity')::integer AS quantity
              FROM jsonb_array_elements(items) AS i) AS s
     WHERE p.id = s.product_id;

    INSERT INTO hp.orders (tenant, cart_id, total, items, email, address)
    VALUES (NEW.tenant, NEW.id, total, items, NEW.email, NEW.address);

    RETURN NEW;
END;
$$;

CREATE TRIGGER cart_reserve_stock
BEFORE UPDATE OF completed ON hp.carts
FOR EACH ROW
WHEN (NOT OLD.completed AND NEW.completed)
EXECUTE FUNCTION hp.reserve_stock();
