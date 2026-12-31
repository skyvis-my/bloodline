-- A failed nested link must roll back the entire product creation.
BEGIN;
SET LOCAL ROLE shop;
DO $$
DECLARE
    profile text;
    category text;
    product_key text;
    payload jsonb;
BEGIN
    profile := shop.shipping_profile_write('demo','', '{"name":"Create link proof","type":"default"}',true)
        #>> '{shipping_profile,id}';
    SELECT id INTO STRICT category FROM public.product_category
        WHERE id = 'pcat_drinks' AND metadata->>'tenant' = 'demo' AND deleted_at IS NULL;
    payload := jsonb_build_object('title','Create link proof','shipping_profile_id',profile,
        'categories',jsonb_build_array(jsonb_build_object('id',category)));
    IF shop.request('demo','admin','','publish',
        jsonb_set(payload,'{categories,0,id}','"pcat_second_drinks"')::text,'',true) <> '404'
        OR EXISTS (SELECT FROM public.product WHERE title = 'Create link proof') THEN
        RAISE EXCEPTION 'Product creation accepted a foreign category or retained a partial write';
    END IF;
    product_key := shop.request('demo','admin','','publish',payload::text,'',true)::jsonb #>> '{product,id}';
    IF NOT EXISTS (SELECT FROM public.product_category_product c
        JOIN public.product_shipping_profile s ON s.product_id = c.product_id AND s.deleted_at IS NULL
        WHERE c.product_id = product_key AND c.product_category_id = category AND s.shipping_profile_id = profile) THEN
        RAISE EXCEPTION 'Nested category and shipping profile were not both persisted';
    END IF;
END $$;
ROLLBACK;
