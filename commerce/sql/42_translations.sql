-- Translated strings for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below; 10_locales.sql is not a prerequisite, because no foreign key here names it. As in the
-- other migrations, everything is qualified and no grants are declared: provisioning decides which logins
-- reach these tables.

SET search_path = market, pg_catalog;

-- Where a tenant keeps its wording. id is the handle market.translations.get, .update and .remove take, so
-- the pair is the key every read goes through and one handle means one string per tenant rather than one
-- across the store. The widths restate the parser's own bounds at the boundary, as market.locations does, so
-- a write that reached this table without going through market.translations.create still cannot file a handle
-- no path can name or a string no listing can carry. They count octets rather than characters because the
-- parser bounds bytes, and a string another login wrote has to clear the same ceiling to reach one response.
--
-- locale is the tag the string reads in, in the one spelling market.locales stores a tag in. The CHECK
-- repeats the language-and-region form market.translations.valid_locale accepts, and leaves out the script
-- subtag on purpose: [a-z] and [A-Z] are applied under the C collation because a range in the database
-- collation can admit an accented letter, which is not the same tag to two readers.
--
-- There is no foreign key to market.locales, and that is a decision rather than an omission. A string is
-- filed against a language, and whether the tenant serves that language is the locale registry's business;
-- an arrow between them would either delete wording the moment a locale is retired or refuse the retirement.
-- Nor is (tenant, locale) unique: a tenant holds many strings in one locale, and the handle, not the
-- language, is what identifies a row. Two handles may carry the same wording in the same locale, because a
-- listing shows both and no reader has to choose between them.
CREATE TABLE market.translations (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    locale     text    NOT NULL,
    value      text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(locale) <> '' AND btrim(value) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(value) BETWEEN 1 AND 1024),
    CHECK (locale COLLATE "C" ~ '^[a-z]{2,3}(-[A-Z]{2}|-[0-9]{3})?$'),
    -- The handle is written to be addressed in a path, so it is a lowercase name and nothing a path or a
    -- query has to escape. A dotted key is not among the allowed bytes.
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]+$')
);

-- updated_at is written by market.translations.update. It starts equal to created_at because Postgres fills
-- both defaults in one statement, and a listing that groups by locale is unchanged by a rewrite.

-- No extra index: every read this registry answers goes through (tenant, id), and list() filters on tenant,
-- which both keys lead with. A read by locale alone — a storefront pulling one language's whole set without
-- the handle — has no entry point yet, and that is the change that would ask for (tenant, locale).
