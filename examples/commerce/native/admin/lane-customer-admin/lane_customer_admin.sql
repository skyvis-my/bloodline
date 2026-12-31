-- Lane p15_customer / scope admin: checks for the identity erase rule added to
-- native/sql/60_customers.sql (shop.admin_customer_erase). Run inside one transaction and keep the
-- trailing ROLLBACK, so a passing run leaves no rows behind:
--
--   psql -Xq -v ON_ERROR_STOP=1 -f native/admin/lane-customer-admin/lane_customer_admin.sql
--
-- Every expectation is read off the pinned upstream bodies at the commit recorded in
-- upstream/sources.json: customer/admin/customer.spec.ts lines 515-567 and 569-633, reached through
-- native/customer-admin/erase-cases.mts. shop.admin_customer_erase is the unit this lane adds; the
-- Admin DELETE route only reaches it once the handoff wiring lands, so the end-to-end removal
-- assertions belong to that wiring and are not duplicated here.
--
-- Only objects from native/sql/*.sql are referenced: that glob loads before native/admin/*/*.sql,
-- while native/admin/p[0-9][0-9]_* directories are never installed at all, so nothing here may depend
-- on them. The checks create no relation, so they cannot trip the storage invariant that keeps every
-- table out of the shop namespace.
--
-- The boundary cases use lane_admin_other / lane_auth_other, which no earlier case touches, and
-- compare a snapshot taken immediately before the call: the sole and shared cases above legitimately
-- rewrite their own fixture, so asserting an old value for those rows would test the case order
-- rather than the erase rule.
--
-- The two Admin metadata rules for this lane (a customer patch written "" removes the key, a
-- customer group patch written null keeps the key with a null value) already hold in
-- native/admin/edits/10_customers.sql:180 and native/admin/edits/12_groups.sql:219, so they are
-- exercised by the pinned bodies upstream/native/customers.test.mjs instead of being reimplemented.

BEGIN;

-- Fixtures use handles no other lane claims.
INSERT INTO public.customer (id, email, first_name, has_account, metadata) VALUES
    ('lane_admin_sole', 'sole@lane.test', 'Sole', true, '{"tenant":"lane-a","subject":"sole"}'),
    ('lane_admin_shared', 'shared@lane.test', 'Shared', true, '{"tenant":"lane-a","subject":"shared"}'),
    ('lane_admin_other', 'other@lane.test', 'Other', true, '{"tenant":"lane-a","subject":"other"}');

INSERT INTO public.auth_identity (id, app_metadata) VALUES
    ('lane_auth_sole', '{"tenant":"lane-a","customer_id":"lane_admin_sole"}'),
    ('lane_auth_shared', '{"tenant":"lane-a","customer_id":"lane_admin_shared","user_id":"user_123"}'),
    ('lane_auth_other', '{"tenant":"lane-a","customer_id":"lane_admin_other","user_id":"user_456"}');

INSERT INTO public.provider_identity (id, entity_id, provider, auth_identity_id, user_metadata) VALUES
    ('lane_pid_sole', 'sole@lane.test', 'emailpass', 'lane_auth_sole', '{"email":"sole@lane.test"}'),
    ('lane_pid_shared', 'shared@lane.test', 'emailpass', 'lane_auth_shared', '{"email":"shared@lane.test"}');

DO $lane$
DECLARE
    kept jsonb;
    before jsonb;
    result jsonb;
    refused text;
BEGIN
    -- Sole actor: the identity and its provider identities go.
    result := shop.admin_customer_erase('lane-a', 'lane_auth_sole', 'lane_admin_sole');
    IF result->>'identity' IS DISTINCT FROM 'deleted'
       OR (result->>'providers')::int <> 1 THEN
        RAISE EXCEPTION 'sole actor erase reported %', result;
    END IF;
    -- The result names no PII: no email, no entity id, no metadata.
    IF result ? 'email' OR result ? 'entity_id' OR result ? 'app_metadata' THEN
        RAISE EXCEPTION 'erase result carried a profile field: %', result;
    END IF;
    IF EXISTS (SELECT FROM public.auth_identity WHERE id = 'lane_auth_sole') THEN
        RAISE EXCEPTION 'sole actor left the auth identity behind';
    END IF;
    IF EXISTS (SELECT FROM public.provider_identity WHERE id = 'lane_pid_sole') THEN
        RAISE EXCEPTION 'sole actor left the provider identity behind';
    END IF;

    -- Shared actor: the identity survives, the other actor keeps its value, and only the customer
    -- entry is written null. The provider identity stays because the identity is still in use.
    result := shop.admin_customer_erase('lane-a', 'lane_auth_shared', 'lane_admin_shared');
    IF result->>'identity' IS DISTINCT FROM 'kept'
       OR (result->>'providers')::int <> 1 THEN
        RAISE EXCEPTION 'shared actor erase reported %', result;
    END IF;
    SELECT app_metadata INTO kept FROM public.auth_identity WHERE id = 'lane_auth_shared';
    IF kept->>'user_id' IS DISTINCT FROM 'user_123' THEN
        RAISE EXCEPTION 'shared actor lost the other actor: %', kept;
    END IF;
    IF kept->'customer_id' IS DISTINCT FROM 'null'::jsonb THEN
        RAISE EXCEPTION 'deleted actor was not written null: %', kept;
    END IF;
    IF NOT EXISTS (SELECT FROM public.provider_identity WHERE id = 'lane_pid_shared') THEN
        RAISE EXCEPTION 'kept identity lost its provider identity';
    END IF;

    -- A customer that never had an identity is not an error, and nothing is written for it.
    result := shop.admin_customer_erase('lane-a', NULL, 'lane_admin_sole');
    IF result->>'identity' IS DISTINCT FROM 'absent'
       OR (result->>'providers')::int <> 0 THEN
        RAISE EXCEPTION 'a shopper without an identity was refused: %', result;
    END IF;

    -- Tenant boundary: an identity owned by another tenant is reported absent, and the row the
    -- caller had no claim on is left exactly as it was found.
    SELECT app_metadata INTO before FROM public.auth_identity WHERE id = 'lane_auth_other';
    result := shop.admin_customer_erase('lane-b', 'lane_auth_other', 'lane_admin_other');
    IF result->>'identity' IS DISTINCT FROM 'absent' THEN
        RAISE EXCEPTION 'a cross-tenant erase reported %', result;
    END IF;
    SELECT app_metadata INTO kept FROM public.auth_identity WHERE id = 'lane_auth_other';
    IF kept IS DISTINCT FROM before THEN
        RAISE EXCEPTION 'a cross-tenant erase rewrote another tenant''s identity: %', kept;
    END IF;

    -- An identity that carries a different customer is not this removal's to sever: the call is
    -- refused and again writes nothing.
    SELECT app_metadata INTO before FROM public.auth_identity WHERE id = 'lane_auth_other';
    refused := NULL;
    BEGIN
        PERFORM shop.admin_customer_erase('lane-a', 'lane_auth_other', 'lane_admin_sole');
    EXCEPTION WHEN SQLSTATE 'BC404' THEN
        refused := '404';
    END;
    IF refused IS NULL THEN
        RAISE EXCEPTION 'erase accepted an identity owned by another customer';
    END IF;
    SELECT app_metadata INTO kept FROM public.auth_identity WHERE id = 'lane_auth_other';
    IF kept IS DISTINCT FROM before THEN
        RAISE EXCEPTION 'a refused erase still rewrote the identity: %', kept;
    END IF;

    -- A call without the scope or the handle is refused before any row is read.
    refused := NULL;
    BEGIN
        PERFORM shop.admin_customer_erase('', 'lane_auth_other', 'lane_admin_other');
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        refused := '400';
    END;
    IF refused IS NULL THEN
        RAISE EXCEPTION 'erase accepted an empty tenant';
    END IF;
    refused := NULL;
    BEGIN
        PERFORM shop.admin_customer_erase('lane-a', 'lane_auth_other', '');
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        refused := '400';
    END;
    IF refused IS NULL THEN
        RAISE EXCEPTION 'erase accepted an empty customer handle';
    END IF;

    -- The untouched fixture still carries both of its actors, so no case above reached it.
    SELECT app_metadata INTO kept FROM public.auth_identity WHERE id = 'lane_auth_other';
    IF kept->>'user_id' IS DISTINCT FROM 'user_456'
       OR kept->>'customer_id' IS DISTINCT FROM 'lane_admin_other' THEN
        RAISE EXCEPTION 'a boundary case reached an identity it does not own: %', kept;
    END IF;
END $lane$;

ROLLBACK;
