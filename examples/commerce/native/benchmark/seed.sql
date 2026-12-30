BEGIN;

-- Match the Medusa fixture's free US delivery and zero tax.
UPDATE public.tax_region SET metadata = metadata || '{"rate":0}'::jsonb
WHERE id = 'home' AND metadata->>'tenant' = 'demo';

SELECT shop.api_post_shipping_options('demo', 'admin', '', '', '',
    '{"id":"ground","name":"Ground","country":"us","currency":"usd","amount":0}');

COMMIT;
