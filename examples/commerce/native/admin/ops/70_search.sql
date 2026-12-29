CREATE FUNCTION shop.api_get_search(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    term text := body->>'q';
    pattern text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - 'q' <> '{}'::jsonb
       OR jsonb_typeof(body->'q') IS DISTINCT FROM 'string'
       OR octet_length(term) NOT BETWEEN 1 AND 64
       OR term <> btrim(term)
       OR term COLLATE "C" ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;

    pattern := '%' || replace(replace(replace(term, '!', '!!'), '%', '!%'), '_', '!_') || '%';

    RETURN (
        WITH products AS (
            SELECT p.id, p.title, p.unit_price, p.stock
            FROM shop.product_rows(t, false, NULL) p
            WHERE concat_ws(' ', p.id, p.title) ILIKE pattern ESCAPE '!'
               OR EXISTS (
                   SELECT FROM public.product_variant v
                   WHERE v.product_id = p.internal_id AND v.deleted_at IS NULL
                     AND v.sku ILIKE pattern ESCAPE '!'
               )
            ORDER BY p.id LIMIT 20
        ), orders AS (
            SELECT placed.id, placed.metadata->>'subject' AS subject,
                   placed.metadata->>'status' AS status,
                   shop.order_payment(placed) AS payment, placed.currency_code AS currency
            FROM public."order" placed
            WHERE placed.metadata->>'tenant' = t
              AND placed.deleted_at IS NULL AND NOT placed.is_draft_order
              AND concat_ws(' ', placed.id, placed.metadata->>'subject') ILIKE pattern ESCAPE '!'
            ORDER BY placed.id LIMIT 20
        ), customers AS (
            SELECT c.metadata->>'subject' AS subject, c.email, c.first_name, c.last_name, c.phone
            FROM public.customer c
            WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
              AND c.metadata->>'subject' IS NOT NULL
              AND concat_ws(' ', c.metadata->>'subject', c.email, c.first_name, c.last_name, c.phone)
                  ILIKE pattern ESCAPE '!'
            ORDER BY subject, c.id LIMIT 20
        )
        SELECT jsonb_build_object(
            'q', term, 'window', 20,
            'products', coalesce((SELECT jsonb_agg(p ORDER BY p.id) FROM products p), '[]'::jsonb),
            'orders', coalesce((SELECT jsonb_agg(o ORDER BY o.id) FROM orders o), '[]'::jsonb),
            'customers', coalesce((SELECT jsonb_agg(c ORDER BY c.subject) FROM customers c), '[]'::jsonb)
        )
    );
END $$;
