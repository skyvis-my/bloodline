-- Store credit accounts and the issue ledger for the market schema. Apply after 03_customers.sql, which
-- owns the (tenant, subject) pair an account is bound to, and after the orders migration that sets the
-- pinned search_path convention this file keeps. Nothing here depends on carts or products, so an
-- application that only grants credit needs the catalog for the schema, customers for the pair and this
-- file for the balances. No grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One balance per shopper per currency, the way a Medusa store credit account holds credit. The key is
-- the (tenant, subject, currency) triple rather than a caller-supplied account id, so an issue either
-- opens that shopper's account in that currency or lands on the account that already exists, and
-- guessing an id cannot top up somebody else's money: the writer resolves the id from the pair. The subject
-- is a registered customer rather than a well-formed string, the way Medusa's admin create demands a
-- customer, and the reference is undropped: a customer still holding credit cannot be deleted out from under
-- the balance, unlike market.receipts, which survives the cart it names because it records a request.
-- balance is what a checkout may draw on and granted is the total ever issued. There is no debit path
-- yet, so granted equals balance today and granted >= balance records that none has happened. The
-- ceiling is headroom, not a business limit: balance plus a bounded issue stays far inside bigint, so
-- an over-cap grant is refused by the writer instead of overflowing the column or silently clipping.
-- The unique constraint is also the access path an issue resolves through, so no second index.
CREATE TABLE market.credit_accounts (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    subject    text    NOT NULL,
    currency   text    NOT NULL CHECK (currency ~ '^[a-z]{3}$'),
    balance    bigint  NOT NULL DEFAULT 0 CHECK (balance BETWEEN 0 AND 1000000000),
    granted    bigint  NOT NULL DEFAULT 0 CHECK (granted BETWEEN balance AND 1000000000),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, subject, currency),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    FOREIGN KEY (tenant, subject) REFERENCES market.customers(tenant, subject)
);

-- Every accepted issue, append-only, so a balance can be explained after the fact. seq is the cursor a
-- reconciliation reader takes in order, the same shape as market.outbox. actor is the staff subject the
-- identity hook admitted for the request, recorded because the balance moved is not the issuer's own.
-- amount is positive by construction: a correction is a new row, never an edit of one. The account is
-- named by the tenant-qualified pair, so the foreign key cannot be satisfied by another tenant's row.
CREATE TABLE market.credit_activities (
    seq        bigserial PRIMARY KEY,
    tenant     text    NOT NULL,
    account_id text    NOT NULL,
    actor      text    NOT NULL,
    amount     bigint  NOT NULL CHECK (amount > 0),
    note       text    NOT NULL DEFAULT '',
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (btrim(tenant) <> '' AND btrim(account_id) <> '' AND btrim(actor) <> ''),
    CHECK (octet_length(note) <= 512),
    FOREIGN KEY (tenant, account_id) REFERENCES market.credit_accounts(tenant, id)
);

-- Reads walk one account's history in issue order, which is the only question this table answers.
CREATE INDEX credit_activities_account_idx ON market.credit_activities (tenant, account_id, seq);
