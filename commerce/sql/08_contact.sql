-- Buyer contact for the market cart: the email the receipt names and the destination delivery is priced to.
-- Apply after 01_catalog.sql, which owns market.carts, and after 02_orders.sql. This file takes the next free
-- number instead of renumbering the existing sequence, and it reaches the same state on a fresh database and on
-- one already carrying carts, because it adds columns rather than rewriting the table. No grants are declared:
-- provisioning decides which logins reach these columns, and a runtime role that writes a contact needs both
-- named in its UPDATE column list on market.carts, beside version, quote and details.

SET search_path = market, pg_catalog;

-- The pair lives on the cart row instead of in a table of its own because the two writes that follow a contact
-- edit are already there: the version that advances and the quote that goes null. One statement moves all three,
-- so a cart cannot be read at a version whose quote still prices the destination it replaced.
--
-- Both columns are nullable and NULL means not yet given. A cart opens before the shopper says who they are, and
-- it can be quoted and completed on the address the checkout body carries, so a contact is never a precondition
-- for a price.
--
-- These columns are not market.carts.details, which is the whole checkout request: the pricing workflow writes
-- it and the order copies it verbatim at completion, so it is what an order records as the buyer's own answer.
-- The pair below is what a contact form collects, on a cart that may never have quoted at all. A contact write
-- may refresh details from them, and that cannot mislead an order: the same statement clears the quote, and
-- completion refuses a cart with no quote, so every order carries the details the last quote wrote over it.
--
-- No FK to market.customers: a guest cart has no profile row, and editing a profile must not rewrite the contact
-- on carts that were already placed. No index either: the pair is only ever read with the cart that owns it.
--
-- The email ceiling is spelled here because the module holds the same one. The ceiling on the address is not,
-- because it bounds the bytes the storefront sent and jsonb stores the value re-serialised, so the two numbers
-- would not be measuring the same thing; that bound stays with market.contact alone.
ALTER TABLE market.carts
    ADD COLUMN email text
        CHECK (email IS NULL OR (btrim(email) <> '' AND octet_length(email) <= 254)),
    ADD COLUMN shipping_address jsonb
        CHECK (shipping_address IS NULL OR (
            jsonb_typeof(shipping_address) = 'object'
            AND COALESCE(shipping_address ->> 'country', '') ~ '^[a-z]{2}$'
        ));

-- The destination is matched exactly against the country a delivery rate serves, so an address without a two
-- letter lowercase code is one no rate can price. The remaining members are left to the storefront: regions spell
-- an address differently and nothing in this schema reads them.
