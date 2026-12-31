-- Exercise both orderings of a cart change and the first authorization claim.
\set ON_ERROR_STOP on
BEGIN;

CREATE TEMP TABLE authorization_fixture (
    scenario text PRIMARY KEY,
    cart_id text NOT NULL,
    quoted_cart jsonb NOT NULL,
    collection_id text NOT NULL,
    session_id text NOT NULL
) ON COMMIT DROP;

DO $$
DECLARE
    scenario text;
    cart_id text;
    quoted_cart jsonb;
    revised_cart jsonb;
    collection_id text;
    session_id text;
    destination constant jsonb := '{"email":"authorization@example.test","country":"us","address":"1 Main St","coupon":""}';
BEGIN
    PERFORM provider_payment.enable('stripe');
    FOREACH scenario IN ARRAY ARRAY['stale', 'claimed'] LOOP
        cart_id := shop.cart_create('demo', 'authorization-test', '', '{}') #>> '{cart,id}';
        PERFORM shop.add_line('demo', 'authorization-test', cart_id, '{"product_id":"tea","quantity":1}');
        quoted_cart := shop.quote('demo', 'authorization-test', cart_id, destination)->'cart';
        collection_id := shop.collection('demo', 'authorization-test', '', jsonb_build_object('cart_id', cart_id))
            #>> '{payment_collection,id}';
        session_id := shop.session('demo', 'authorization-test', collection_id,
            '{"provider_id":"external","data":{"payment_method":"pm_AuthorizationTest"}}') #>> '{payment_session,id}';
        -- Collection creation adds the payment projection without repricing.
        revised_cart := shop.cart_get('demo', 'authorization-test', cart_id, '{}')->'cart';
        IF revised_cart#>>'{payment_collection,id}' IS DISTINCT FROM collection_id
           OR revised_cart - 'payment_collection' IS DISTINCT FROM quoted_cart THEN
            RAISE EXCEPTION 'Collection projection changed the authorized cart';
        END IF;
        quoted_cart := revised_cart;
        INSERT INTO pg_temp.authorization_fixture VALUES (scenario, cart_id, quoted_cart, collection_id, session_id);

        IF scenario = 'stale' THEN
            revised_cart := shop.quote('demo', 'authorization-test', cart_id, destination)->'cart';
            IF revised_cart->'quote' IS DISTINCT FROM quoted_cart->'quote'
               OR (revised_cart->>'version')::numeric IS DISTINCT FROM (quoted_cart->>'version')::numeric + 1 THEN
                RAISE EXCEPTION 'Expected an unchanged quote at a new version before the first claim';
            END IF;
        END IF;
    END LOOP;
END
$$;

-- Start a new statement so the queued jobs are due at the worker's statement_timestamp().
DO $$
DECLARE
    stale pg_temp.authorization_fixture;
    current_cart pg_temp.authorization_fixture;
    claim record;
    expected_state text;
BEGIN
    SELECT * INTO STRICT stale FROM pg_temp.authorization_fixture WHERE scenario = 'stale';
    SELECT * INTO STRICT current_cart FROM pg_temp.authorization_fixture WHERE scenario = 'claimed';
    SELECT * INTO STRICT claim FROM provider_payment.take('stripe');
    IF (claim.operation, claim.payment_collection_id, claim.first_attempt)
       IS DISTINCT FROM ('authorize', current_cart.collection_id, 'true') THEN
        RAISE EXCEPTION 'Worker did not claim the current authorization on its first attempt';
    END IF;
    IF EXISTS (SELECT FROM provider_payment.take('stripe')) OR NOT EXISTS (
        SELECT FROM provider_payment.outbox q
        JOIN public.payment_session s ON s.id = q.session_id
        JOIN public.payment_collection c ON c.id = q.collection_id
        WHERE q.session_id = stale.session_id AND q.operation = 'authorize'
          AND q.state = 'failed' AND q.last_status = 409 AND q.attempts = 0
          AND q.lease IS NULL AND q.first_attempt_at IS NULL
          AND s.status = 'pending_authorization' AND s.authorized_at IS NULL
          AND c.authorized_amount IS NULL
    ) THEN
        RAISE EXCEPTION 'Stale authorization was not failed locally before any provider attempt';
    END IF;

    FOREACH expected_state IN ARRAY ARRAY['pending', 'succeeded'] LOOP
        IF expected_state = 'succeeded' THEN
            IF provider_payment.finish(claim.intent_id, claim.lease_id::uuid, 200, 'pi_AuthorizationTest')
               IS DISTINCT FROM true THEN
                RAISE EXCEPTION 'The current authorization did not settle';
            END IF;
        END IF;
        IF NOT EXISTS (
            SELECT FROM provider_payment.outbox q
            WHERE q.id = claim.intent_id AND q.state = expected_state AND q.attempts = 1
        ) THEN
            RAISE EXCEPTION 'Expected authorization state %', expected_state;
        END IF;

        BEGIN
            PERFORM shop.add_line('demo', 'authorization-test', current_cart.cart_id, '{"product_id":"tea","quantity":2}');
            RAISE EXCEPTION 'Cart edit succeeded with authorization %', expected_state;
        EXCEPTION WHEN SQLSTATE 'BC409' THEN
            NULL;
        END;

        IF shop.cart_get('demo', 'authorization-test', current_cart.cart_id, '{}')->'cart'
           IS DISTINCT FROM current_cart.quoted_cart THEN
            RAISE EXCEPTION 'A rejected edit changed the cart with authorization %', expected_state;
        END IF;
    END LOOP;

    IF shop.checkout('demo', 'authorization-test', current_cart.cart_id,
        jsonb_build_object('version', current_cart.quoted_cart->'version'))
       IS DISTINCT FROM '{"decision":"applied"}'::jsonb THEN
        RAISE EXCEPTION 'Checkout did not complete the authorized cart';
    END IF;
    IF NOT EXISTS (
        SELECT FROM public.cart c
        JOIN public.order_payment_collection link ON link.order_id = c.id AND link.deleted_at IS NULL
        WHERE c.id = current_cart.cart_id AND c.completed_at IS NOT NULL
          AND link.payment_collection_id = current_cart.collection_id
    ) THEN
        RAISE EXCEPTION 'Checkout did not retain the authorized collection on the order';
    END IF;
END
$$;

ROLLBACK;
