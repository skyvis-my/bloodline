-- Cart tax provider lane: persists the provider payload the store tax projection reads back.
-- native/sql/18_provider.sql resolves shop.cart_provider_data from the Medusa provider row and
-- the lane-registered module options, so this lane keeps the shop namespace relation-free.
CREATE FUNCTION shop.persist_line_taxes(t text, rid text) RETURNS void
LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    INSERT INTO public.cart_line_item_tax_line AS saved
        (id, item_id, tax_rate_id, code, rate, provider_id, data, metadata)
    SELECT 'caltax_' || line.id, line.id, rated.id, r.code, (rated.bps / 100)::real,
           zone.provider_id, zone.data,
           jsonb_build_object('cart_version', quoted.metadata->'version')
    FROM public.cart_line_item line
    JOIN public.cart quoted ON quoted.id = rid
    JOIN LATERAL (
        SELECT nullif(quoted.metadata->'pricing_line_taxes'->line.id->>'id', '') AS id,
               (quoted.metadata->'pricing_line_taxes'->line.id->>'rate')::numeric AS bps
    ) rated ON rated.id IS NOT NULL AND rated.bps BETWEEN 0 AND 10000
    JOIN public.tax_rate r ON r.id = rated.id AND r.metadata->>'tenant' = t
        AND r.deleted_at IS NULL AND r.rate::numeric = rated.bps
    JOIN LATERAL (
        SELECT host.provider_id, shop.cart_provider_data(host.provider_id) AS data
        FROM (
            -- Only a top-level tax region carries a provider. A rate filed by country hangs
            -- on a private registry row, so the editable region for the same destination is
            -- the next place the selected provider can come from.
            SELECT coalesce(own.provider_id, up.provider_id, area.provider_id) AS provider_id
            FROM public.tax_region own
            LEFT JOIN public.tax_region up ON up.id = own.parent_id
                AND up.deleted_at IS NULL AND up.metadata->>'tenant' = t
            LEFT JOIN LATERAL (
                SELECT nation.provider_id FROM public.tax_region nation
                WHERE nation.deleted_at IS NULL AND nation.parent_id IS NULL
                  AND nation.provider_id IS NOT NULL AND nation.metadata->>'tenant' = t
                  AND nation.metadata->>'kind' = 'tax_region'
                  AND coalesce(nation.metadata->>'country', nation.country_code) =
                      coalesce(own.metadata->>'country', own.country_code)
                ORDER BY nation.updated_at DESC, nation.id LIMIT 1
            ) area ON coalesce(own.provider_id, up.provider_id) IS NULL
            WHERE own.id = r.tax_region_id AND own.deleted_at IS NULL
                AND own.metadata->>'tenant' = t
        ) host WHERE host.provider_id IS NOT NULL
    ) zone ON zone.data IS NOT NULL
    WHERE line.cart_id = rid AND line.deleted_at IS NULL
    ON CONFLICT (id) DO UPDATE
    SET tax_rate_id = excluded.tax_rate_id, code = excluded.code, rate = excluded.rate,
        provider_id = excluded.provider_id, data = excluded.data, metadata = excluded.metadata,
        updated_at = now()
    WHERE saved.deleted_at IS NULL
      AND EXISTS (SELECT 1 FROM public.cart_line_item mine
                  WHERE mine.id = saved.item_id AND mine.cart_id = rid
                    AND mine.deleted_at IS NULL);

    -- A line keeps its rate, so the upsert above never touches it once its region's provider is
    -- removed, switched back to the system default, or disabled, and the payload it carried would
    -- otherwise survive. Clear that payload for the current cart only when the configured provider
    -- now resolves to nothing; a line with a live provider keeps its stored data through the upsert.
    UPDATE public.cart_line_item_tax_line AS stale
    SET provider_id = NULL, data = NULL, updated_at = now()
    WHERE stale.deleted_at IS NULL
      AND (stale.provider_id IS NOT NULL OR stale.data IS NOT NULL)
      AND EXISTS (
        SELECT 1
        FROM public.cart_line_item line
        JOIN public.cart quoted ON quoted.id = rid
        JOIN LATERAL (
            SELECT nullif(quoted.metadata->'pricing_line_taxes'->line.id->>'id', '') AS id,
                   (quoted.metadata->'pricing_line_taxes'->line.id->>'rate')::numeric AS bps
        ) rated ON rated.id IS NOT NULL AND rated.bps BETWEEN 0 AND 10000
        JOIN public.tax_rate r ON r.id = rated.id AND r.metadata->>'tenant' = t
            AND r.deleted_at IS NULL AND r.rate::numeric = rated.bps
        LEFT JOIN public.tax_region own ON own.id = r.tax_region_id
            AND own.deleted_at IS NULL AND own.metadata->>'tenant' = t
        LEFT JOIN public.tax_region up ON up.id = own.parent_id
            AND up.deleted_at IS NULL AND up.metadata->>'tenant' = t
        LEFT JOIN LATERAL (
            SELECT nation.provider_id FROM public.tax_region nation
            WHERE nation.deleted_at IS NULL AND nation.parent_id IS NULL
              AND nation.provider_id IS NOT NULL AND nation.metadata->>'tenant' = t
              AND nation.metadata->>'kind' = 'tax_region'
              AND coalesce(nation.metadata->>'country', nation.country_code) =
                  coalesce(own.metadata->>'country', own.country_code)
            ORDER BY nation.updated_at DESC, nation.id LIMIT 1
        ) area ON coalesce(own.provider_id, up.provider_id) IS NULL
        WHERE line.cart_id = rid AND line.deleted_at IS NULL
          AND stale.id = 'caltax_' || line.id AND stale.item_id = line.id
          AND shop.cart_provider_data(coalesce(own.provider_id, up.provider_id, area.provider_id)) IS NULL
      );
$$;
