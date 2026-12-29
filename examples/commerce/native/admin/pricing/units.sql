CREATE FUNCTION shop.pricing_groups(t text, customer_key text)
RETURNS TABLE (id text, external_id text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT g.id, g.metadata->>'external_id'
    FROM public.customer c
    JOIN public.customer_group_customer membership ON membership.customer_id = c.id
        AND membership.deleted_at IS NULL
    JOIN public.customer_group g ON g.id = membership.customer_group_id
        AND g.deleted_at IS NULL AND g.metadata->>'tenant' = t
    WHERE c.id = customer_key AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
$$;

CREATE FUNCTION shop.pricing_unit(t text, set_id text, base numeric, currency text,
                                  qty numeric, region text, audiences jsonb)
RETURNS numeric
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT least(base, (
        SELECT min(candidate.amount)
        FROM public.price candidate
        JOIN public.price_list list ON list.id = candidate.price_list_id
        WHERE candidate.price_set_id = set_id
          AND candidate.currency_code = currency AND candidate.deleted_at IS NULL
          AND list.metadata->>'tenant' = t AND list.deleted_at IS NULL AND list.status = 'active'
          AND list.type = 'sale'
          AND (list.starts_at IS NULL OR list.starts_at <= statement_timestamp())
          AND (list.ends_at IS NULL OR list.ends_at > statement_timestamp())
          AND (candidate.min_quantity IS NULL OR candidate.min_quantity <= qty)
          AND (candidate.max_quantity IS NULL OR candidate.max_quantity >= qty)
          AND NOT EXISTS (
              SELECT FROM public.price_list_rule audience
              WHERE audience.price_list_id = list.id AND audience.deleted_at IS NULL
                AND (audience.attribute = 'customer.groups.id'
                     AND jsonb_typeof(audience.value) = 'array'
                     AND EXISTS (
                         SELECT FROM jsonb_array_elements_text(audiences) AS member(id)
                         WHERE audience.value ? member.id
                     )) IS NOT TRUE
          )
          -- Native regional rules accept the region's external or physical ID.
          AND NOT EXISTS (
              SELECT FROM public.price_rule rule
              WHERE rule.price_id = candidate.id AND rule.deleted_at IS NULL
                AND NOT (
                    rule.attribute = 'region_id' AND rule.operator = 'eq' AND EXISTS (
                        SELECT FROM public.region area WHERE area.id = region AND area.deleted_at IS NULL
                          AND (area.metadata->>'tenant' = t OR
                               (area.id = 'reg_us' AND area.metadata->>'tenant' IS NULL))
                          AND rule.value IN (area.id, area.metadata->>'external_id')
                    )
                )
          )
    ))
$$;
