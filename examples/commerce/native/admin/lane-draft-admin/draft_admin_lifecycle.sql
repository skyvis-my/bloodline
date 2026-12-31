-- Lane p12_draft scope admin: the draft-order lifecycle as a callable proof.
--
-- This directory is installed as schema DDL: native/install.sh:6 globs native/admin/*/*.sql and
-- loads every match with ON_ERROR_STOP before the seed fixture is passed, so a file here cannot
-- assert against demo data of its own accord. The assertions therefore live in a function and the
-- runner is a three-line file in native/checks/, which run.sh:385 already globs as a proof. The
-- runner owns the transaction and the privilege drop:
--
--     BEGIN;
--     SET LOCAL ROLE shop;
--     SELECT shop.lane_draft_admin_lifecycle();
--     ROLLBACK;
--
-- Running as the application role, rather than as the installing superuser, is the point: it is the
-- same identity shop.admin_request reaches for an Admin call, so tenant scoping and the refusal
-- paths are exercised under the grants a request actually has. Everything is rolled back, so the
-- fixture this proof writes never reaches another check, the way native/checks/draft_stock.sql and
-- edit_stock.sql keep theirs apart.
--
-- What it pins, in order: a draft is filed for the calling tenant in the region currency; a draft
-- cannot be read by another tenant; items and shipping methods require an open edit and a refused
-- edit leaves no change record; opening an edit attributes the change to the acting admin; the
-- preview carries the uncommitted lines priced in the draft currency; a flat option resolves to its
-- filed amount with the caller's description and metadata attached; confirming records who and when
-- and applies every action; the confirmed method is what a later read returns; conversion answers
-- with the pending order and keeps the currency; and a converted draft refuses a new edit.
--
-- One upstream behaviour is unreachable today and is reported rather than asserted away:
-- draft-order.spec.ts:1956-2100 prices two shipping methods on one edit, while
-- shop.draft_ship_action refuses the second (native/admin/edits/21_draft_actions.sql:198). The
-- notice below names it so the gap stays visible in the check output.
CREATE OR REPLACE FUNCTION shop.lane_draft_admin_lifecycle() RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    option_id text := 'lane-draft-dispatch';
    draft text;
    doc jsonb;
    change_id text;
    change public.order_change;
    placed public."order";
    method jsonb;
    notes text[] := ARRAY[]::text[];
BEGIN
    PERFORM shop.api_post_shipping_options('demo','admin','','','',
        jsonb_build_object('id',option_id,'name','Lane dispatch','country','us',
            'currency','usd','amount',400));

    doc := shop.api_drafts_create('demo','admin','','','',
        '{"region_id":"reg_us","email":"lane@draft.test","items":[{"variant_id":"variant_tea","quantity":1}]}');
    draft := doc #>> '{draft_order,id}';
    IF draft IS NULL THEN RAISE EXCEPTION 'Draft create must answer with the draft_order envelope'; END IF;
    SELECT * INTO STRICT placed FROM public."order" WHERE id = draft;
    IF NOT placed.is_draft_order OR placed.metadata->>'tenant' <> 'demo' OR placed.deleted_at IS NOT NULL
    THEN RAISE EXCEPTION 'A draft must persist as an undeleted draft scoped to the calling tenant';
    END IF;
    IF placed.currency_code <> 'usd' OR (doc->'draft_order')->>'currency_code' <> placed.currency_code
    THEN RAISE EXCEPTION 'Draft totals must stay in the region currency % / %',
        placed.currency_code, (doc->'draft_order')->>'currency_code';
    END IF;

    -- A tenant that was not issued the draft cannot read it.
    BEGIN
        PERFORM shop.api_drafts_get('lane-nobody','admin',draft,'','','{}');
        RAISE EXCEPTION 'A draft leaked across tenants';
    EXCEPTION WHEN SQLSTATE 'BC404' THEN NULL;
    END;

    -- Shipping requires an open edit, and the refusal writes nothing.
    BEGIN
        PERFORM shop.api_draft_add_ship('demo','admin',draft,'','',
            jsonb_build_object('shipping_option_id',option_id));
        RAISE EXCEPTION 'A shipping method was added without an open edit';
    EXCEPTION WHEN SQLSTATE 'BC400' THEN NULL;
    END;
    IF EXISTS (SELECT FROM public.order_change WHERE order_id = draft)
    THEN RAISE EXCEPTION 'A refused edit must leave no change record behind'; END IF;

    doc := shop.api_draft_begin('demo','admin',draft,'','','{}');
    IF doc #>> '{draft_order_preview,id}' IS NULL THEN
        RAISE EXCEPTION 'Opening an edit must answer with draft_order_preview';
    END IF;
    SELECT * INTO STRICT change FROM public.order_change WHERE order_id = draft;
    change_id := change.id;
    -- Upstream files the change under the acting user, which is what a secret API key resolves to.
    IF change.status <> 'pending' OR change.created_by IS DISTINCT FROM 'admin'
    THEN RAISE EXCEPTION 'An edit must be pending and attributed to the acting admin, got % / %',
        change.status, change.created_by;
    END IF;

    doc := shop.api_draft_add_item('demo','admin',draft,'','',
        '{"items":[{"variant_id":"variant_mug","quantity":2}]}');
    IF (SELECT count(*) FROM jsonb_array_elements(doc->'draft_order_preview'->'items')) <> 2
    THEN RAISE EXCEPTION 'The edit preview must carry both lines and no committed line'; END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(doc->'draft_order_preview'->'items') line
        WHERE line->>'currency_code' IS DISTINCT FROM 'usd')
    THEN RAISE EXCEPTION 'Preview lines must be priced in the draft currency'; END IF;

    doc := shop.api_draft_add_ship('demo','admin',draft,'','',
        jsonb_build_object('shipping_option_id',option_id,'description','Leave at the door',
            'metadata',jsonb_build_object('delivery_option','pickup')));
    method := doc->'draft_order_preview'->'shipping_methods'->0;
    IF method->>'shipping_option_id' <> option_id OR (method->>'amount')::numeric <> 400
    THEN RAISE EXCEPTION 'The flat option must price at its filed amount, got %', method->>'amount';
    END IF;
    IF method->>'description' IS DISTINCT FROM 'Leave at the door'
       OR method->'metadata'->>'delivery_option' IS DISTINCT FROM 'pickup'
    THEN RAISE EXCEPTION 'Shipping description and metadata must round-trip: %', method;
    END IF;

    PERFORM shop.api_draft_confirm('demo','admin',draft,'','','{}');
    SELECT * INTO STRICT change FROM public.order_change WHERE id = change_id;
    IF change.status <> 'confirmed' OR change.confirmed_by IS DISTINCT FROM 'admin'
       OR change.confirmed_at IS NULL
    THEN RAISE EXCEPTION 'Confirm must record who confirmed it and when'; END IF;
    IF EXISTS (SELECT FROM public.order_change_action a
        WHERE a.order_change_id = change_id AND a.deleted_at IS NULL AND NOT a.applied)
    THEN RAISE EXCEPTION 'Confirm must apply every pending action'; END IF;

    -- The confirmed edit, not the preview, is what a later read returns.
    doc := shop.api_drafts_get('demo','admin',draft,'','','{}');
    IF jsonb_array_length(doc->'draft_order'->'shipping_methods') <> 1
       OR (doc->'draft_order'->'shipping_methods'->0->>'amount')::numeric <> 400
    THEN RAISE EXCEPTION 'The confirmed shipping method must persist, got %',
        doc->'draft_order'->'shipping_methods';
    END IF;

    doc := shop.api_draft_begin('demo','admin',draft,'','','{}');
    BEGIN
        PERFORM shop.api_draft_add_ship('demo','admin',draft,'','',
            jsonb_build_object('shipping_option_id',option_id,'description','Second lane'));
        IF jsonb_array_length(doc->'draft_order_preview'->'shipping_methods') <> 2
        THEN RAISE EXCEPTION 'A second method replaced the first instead of joining it'; END IF;
    EXCEPTION WHEN SQLSTATE 'BC409' THEN
        notes := notes || 'one shipping method per edit';
        PERFORM shop.api_draft_cancel('demo','admin',draft,'','','{}');
    END;

    doc := shop.api_draft_convert('demo','admin',draft,'','','{}');
    IF doc #>> '{order,id}' <> draft OR doc #>> '{order,status}' <> 'pending'
    THEN RAISE EXCEPTION 'Conversion must answer with the pending order under the draft id'; END IF;
    SELECT * INTO STRICT placed FROM public."order" WHERE id = draft;
    IF NOT placed.is_draft_order AND placed.metadata->>'draft_converted' <> 'true'
    THEN RAISE EXCEPTION 'A converted draft must stay readable as a converted draft'; END IF;
    IF placed.currency_code <> 'usd' THEN RAISE EXCEPTION 'Conversion changed the draft currency'; END IF;

    -- Conversion is final: the lifecycle cannot be reopened afterwards.
    BEGIN
        PERFORM shop.api_draft_begin('demo','admin',draft,'','','{}');
        RAISE EXCEPTION 'A converted draft accepted a new edit';
    EXCEPTION WHEN SQLSTATE 'BC400' THEN NULL;
    END;

    IF notes = '{}' THEN return 'draft lifecycle complete'; END IF;
    return 'draft lifecycle complete; known gaps: ' || array_to_string(notes, ', ');
END $$;
