-- p09_loyalty admin: gift cards, store credit accounts and the credit ledger.
--
-- Upstream keeps no balance column: `retrieveAccountStats` sums the live transactions on every read,
-- so this lane stores no balance either. An account's worth is always recomputable from its ledger,
-- which makes "the ledger and the reported balance disagree" a checkable bug rather than a state.
--
-- Persistence stays in `public`. `shop` and `market` own no tables here, and every read and write is
-- narrowed by the tenant the HTTP layer resolved, never by a subject or an id the caller sent.
--
-- Upstream's uniqueness keys are global because one database serves one storefront. Here `tenant`
-- joins each key, so a code another tenant holds cannot collide with, shadow or leak this tenant's
-- rows. That is the only deliberate divergence from the pinned migrations.

CREATE TABLE IF NOT EXISTS public.loyalty_gift_card (
    id text NOT NULL,
    tenant text NOT NULL,
    status text NOT NULL,
    code text NOT NULL,
    currency_code text NOT NULL,
    value numeric NOT NULL,
    raw_value jsonb NOT NULL,
    line_item_id text,
    reference text,
    reference_id text,
    note text,
    metadata jsonb,
    expires_at timestamp with time zone,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at timestamp with time zone,
    CONSTRAINT loyalty_gift_card_pkey PRIMARY KEY (id),
    CONSTRAINT loyalty_gift_card_opaque_id CHECK (id ~ '^gcard_[0-9a-f]{32}$'),
    CONSTRAINT loyalty_gift_card_tenant CHECK (tenant <> ''),
    -- Upstream defaults a card to `pending` and the creation workflow flips it to `redeemed` in the
    -- same run, so a card that is neither has never completed issuance.
    CONSTRAINT loyalty_gift_card_status CHECK (status IN ('pending', 'redeemed')),
    -- Admin creation is validated as `z.number().min(1)`; a card may never carry a spendable value
    -- that is zero, negative or so large that the ledger could not represent it exactly.
    CONSTRAINT loyalty_gift_card_value CHECK (value > 0 AND value <= 999_999_999_999),
    CONSTRAINT loyalty_gift_card_raw_value CHECK (raw_value = shop.raw(value)),
    CONSTRAINT loyalty_gift_card_code CHECK (octet_length(code) BETWEEN 1 AND 128),
    CONSTRAINT loyalty_gift_card_currency CHECK (octet_length(currency_code) = 3),
    CONSTRAINT loyalty_gift_card_reference CHECK (reference IS NULL OR octet_length(reference) BETWEEN 1 AND 128),
    -- An expiry in the past is a real state: it reads back as an expired card, so the column is
    -- unconstrained beyond its type and the handlers refuse a value that is not an instant.
    CONSTRAINT loyalty_gift_card_metadata CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object')
);

-- One live code per tenant. Duplicate creation is refused with 400 upstream, not 409, because the
-- uniqueness comes from this index rather than an explicit pre-check in the service.
CREATE UNIQUE INDEX IF NOT EXISTS loyalty_gift_card_live_code
    ON public.loyalty_gift_card (tenant, code) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS loyalty_gift_card_live_list
    ON public.loyalty_gift_card (tenant, created_at, id) WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.store_credit_account (
    id text NOT NULL,
    tenant text NOT NULL,
    currency_code text NOT NULL,
    customer_id text,
    code text,
    metadata jsonb,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at timestamp with time zone,
    CONSTRAINT store_credit_account_pkey PRIMARY KEY (id),
    CONSTRAINT store_credit_account_opaque_id CHECK (id ~ '^sc_acc_[0-9a-f]{32}$'),
    CONSTRAINT store_credit_account_tenant CHECK (tenant <> ''),
    CONSTRAINT store_credit_account_currency CHECK (octet_length(currency_code) = 3),
    CONSTRAINT store_credit_account_code CHECK (code IS NULL OR octet_length(code) BETWEEN 1 AND 128)
);

-- Upstream enforces one account per (customer, currency) only when a customer is attached: the
-- anonymous accounts that gift cards redeem into carry no customer and are deliberately repeatable.
CREATE UNIQUE INDEX IF NOT EXISTS store_credit_account_live_customer_currency
    ON public.store_credit_account (tenant, customer_id, currency_code)
    WHERE deleted_at IS NULL AND customer_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS store_credit_account_live_code
    ON public.store_credit_account (tenant, code) WHERE deleted_at IS NULL AND code IS NOT NULL;
CREATE INDEX IF NOT EXISTS store_credit_account_live_list
    ON public.store_credit_account (tenant, created_at, id) WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.store_credit_account_transaction (
    id text NOT NULL,
    -- Movements booked inside one transaction share an instant, so `created_at` cannot order a ledger
    -- and a uuid tie-break is meaningless. The ledger needs its own insertion order: it is what makes
    -- "the account never went overdrawn" a question with one answer.
    seq bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    tenant text NOT NULL,
    account_id text NOT NULL,
    amount numeric NOT NULL,
    raw_amount jsonb NOT NULL,
    type text NOT NULL,
    reference text NOT NULL,
    reference_id text NOT NULL,
    note text,
    metadata jsonb,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at timestamp with time zone,
    CONSTRAINT store_credit_account_transaction_pkey PRIMARY KEY (id),
    CONSTRAINT store_credit_account_transaction_opaque_id CHECK (id ~ '^sc_trx_[0-9a-f]{32}$'),
    CONSTRAINT store_credit_account_transaction_tenant CHECK (tenant <> ''),
    -- A debit row stores a positive amount and `type` carries the sign. That is what keeps the
    -- non-negativity invariant expressible as one column check instead of a trigger.
    CONSTRAINT store_credit_account_transaction_amount CHECK (amount > 0 AND amount <= 999_999_999_999),
    CONSTRAINT store_credit_account_transaction_raw CHECK (raw_amount = shop.raw(amount)),
    CONSTRAINT store_credit_account_transaction_type CHECK (type IN ('credit', 'debit')),
    CONSTRAINT store_credit_account_transaction_reference CHECK (octet_length(reference) BETWEEN 1 AND 128),
    CONSTRAINT store_credit_account_transaction_reference_id CHECK (octet_length(reference_id) BETWEEN 1 AND 128),
    CONSTRAINT store_credit_account_transaction_account FOREIGN KEY (account_id)
        REFERENCES public.store_credit_account (id) ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS store_credit_account_transaction_live_account
    ON public.store_credit_account_transaction (account_id, seq) WHERE deleted_at IS NULL;

-- The gift-card-to-account relation is a link entity upstream, and a card redeems into exactly one
-- account. Keeping it a table rather than a column on the card is what lets the checks prove that a
-- redeemed card has one account and an unredeemed card has none.
CREATE TABLE IF NOT EXISTS public.loyalty_gift_card_account (
    gift_card_id text NOT NULL,
    store_credit_account_id text NOT NULL,
    tenant text NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT loyalty_gift_card_account_pkey PRIMARY KEY (gift_card_id),
    CONSTRAINT loyalty_gift_card_account_unique UNIQUE (store_credit_account_id),
    CONSTRAINT loyalty_gift_card_account_card FOREIGN KEY (gift_card_id)
        REFERENCES public.loyalty_gift_card (id) ON UPDATE CASCADE,
    CONSTRAINT loyalty_gift_card_account_account FOREIGN KEY (store_credit_account_id)
        REFERENCES public.store_credit_account (id) ON UPDATE CASCADE,
    CONSTRAINT loyalty_gift_card_account_tenant CHECK (tenant <> '')
);

-- One aggregate over the ledger, used by every projection that reports credits, debits or balance.
-- Mirrors upstream `retrieveAccountStats`: a LEFT JOIN so an account with no transactions still
-- reports zeros rather than disappearing from its own list row.
--
-- The parameter is deliberately not named `account_id`: inside a SQL function body a bare name that
-- also names a column of a relation in scope resolves to the column, which would silently sum the
-- whole ledger instead of one account's.
CREATE FUNCTION shop.loyalty_stats(t text, wanted_id text) RETURNS TABLE
    (credits numeric, debits numeric, balance numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'credit'), 0),
        coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'debit'), 0),
        coalesce(sum(CASE WHEN tr.type = 'credit' THEN tr.amount ELSE -tr.amount END), 0)
    FROM public.store_credit_account AS held
    LEFT JOIN public.store_credit_account_transaction AS tr
        ON tr.account_id = held.id AND tr.tenant = held.tenant AND tr.deleted_at IS NULL
    WHERE held.id = wanted_id AND held.tenant = t AND held.deleted_at IS NULL
$$;

-- Upstream `generateCode(prefix, sections)`: four characters per section drawn from a 32-character
-- alphabet that omits 0, O, 1 and I, joined with dashes behind the prefix. Randomness comes from
-- gen_random_uuid so no entropy source outside the database is needed.
CREATE FUNCTION shop.loyalty_code(prefix text, sections integer) RETURNS text
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH drawn AS (
        SELECT (n - 1) / 4 AS chunk,
            -- substr is declared over integer offsets, so the drawn index is cast back from bigint.
            substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789'::text,
                (1 + (('x' || substr(md5(gen_random_uuid()::text), 1, 7))::bit(28)::bigint % 32))::integer,
                1::integer) AS glyph,
            n
        FROM generate_series(1, coalesce(sections, 4) * 4) AS n
    ), chunks AS (
        SELECT chunk, string_agg(glyph, '' ORDER BY n) AS section FROM drawn GROUP BY chunk
    )
    SELECT coalesce(nullif(prefix, ''), '') ||
        CASE WHEN nullif(prefix, '') IS NULL THEN '' ELSE '-' END ||
        string_agg(section, '-' ORDER BY chunk)
    FROM chunks
$$;

-- Field selection follows the pinned transform config. A plain list replaces the defaults; a leading
-- star asks for a relation and is *additive*, because the pinned credit cases read balance, credits and
-- transactions together from `?fields=*transactions`. The leaf of a dotted relation path is kept too, so
-- `*store_credit_account.transactions` reaches the nested document as `transactions`.
CREATE FUNCTION shop.loyalty_select(selection text, defaults text[]) RETURNS text[]
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH asked AS (
        SELECT btrim(f) AS name FROM unnest(string_to_array(coalesce(selection, ''), ',')) AS f
        WHERE btrim(f) <> ''
    ), drawn AS (
        SELECT CASE WHEN left(name, 1) = '*' THEN substr(name::text, 2::integer, 100000::integer)
            ELSE name END AS name,
            left(name, 1) = '*' AS extra
        FROM asked
    )
    SELECT CASE WHEN NOT EXISTS (SELECT FROM drawn WHERE NOT extra) THEN defaults
        ELSE (SELECT coalesce(array_agg(DISTINCT name), '{}'::text[]) FROM drawn WHERE NOT extra)
    END || (SELECT coalesce(array_agg(DISTINCT CASE WHEN strpos(name, '.') = 0 THEN name
                -- `*store_credit_account.transactions` has to reach the nested document by its own
                -- field name, so a dotted path contributes the part after the last dot.
                ELSE substr(name::text, (strpos(name, '.') + 1)::integer, 100000::integer) END),
            '{}'::text[]) FROM drawn WHERE extra)
$$;

CREATE FUNCTION shop.loyalty_keep(doc jsonb, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(entry.key, entry.value), '{}'::jsonb)
    FROM jsonb_each(doc) AS entry WHERE entry.key = ANY(fields)
$$;

-- The timestamps are rendered the way the pinned HTTP layer renders them: UTC with milliseconds, so a
-- projected `expires_at` is comparable without knowing the server timezone.
CREATE FUNCTION shop.loyalty_stamp(stamped timestamp with time zone) RETURNS text
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN stamped IS NULL THEN NULL
        ELSE to_char(stamped AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END
$$;

REVOKE EXECUTE ON FUNCTION
    shop.loyalty_stats(text, text), shop.loyalty_code(text, integer), shop.loyalty_select(text, text[]),
    shop.loyalty_keep(jsonb, text[]), shop.loyalty_stamp(timestamp with time zone)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.loyalty_stats(text, text), shop.loyalty_code(text, integer), shop.loyalty_select(text, text[]),
    shop.loyalty_keep(jsonb, text[]), shop.loyalty_stamp(timestamp with time zone)
TO shop;
GRANT SELECT, INSERT, UPDATE ON
    public.loyalty_gift_card, public.loyalty_gift_card_account,
    public.store_credit_account, public.store_credit_account_transaction
TO shop;
