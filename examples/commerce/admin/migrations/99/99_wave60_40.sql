SET search_path = market, pg_catalog;

ALTER TABLE market.stock_levels ADD COLUMN incoming numeric NOT NULL DEFAULT 0
    CHECK (incoming BETWEEN 0 AND 1000000000 AND scale(incoming) <= 9);
