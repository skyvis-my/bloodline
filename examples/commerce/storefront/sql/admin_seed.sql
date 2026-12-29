INSERT INTO market.variants(tenant,id,product_id,sku,title,unit_price,options)
VALUES ('demo','large','tea','tea-large','Large',1500,'{"size":"large"}');
INSERT INTO market.locales(tenant,locale) VALUES ('demo','en-US');
INSERT INTO market.pricelists(tenant,id,name,currency) VALUES ('demo','spring','Spring','usd');
INSERT INTO market.prices(tenant,pricelist_id,product_id,price) VALUES ('demo','spring','tea',1000);
INSERT INTO market.warehouse(tenant,id,name,country) VALUES ('demo','west','West','us'), ('demo','east','East','us');
INSERT INTO market.locations(tenant,id,name,country) VALUES ('demo','west','West','us');
INSERT INTO market.groups(tenant,id,name) VALUES ('demo','club','Club');
INSERT INTO market.campaigns(tenant,id,title,rate_bps) VALUES ('demo','spring','Spring',100), ('demo','autumn','Autumn',100);
INSERT INTO market.zones(tenant,id,name,country,currency,rate) VALUES ('demo','home','Home','us','usd',500);
INSERT INTO market.shipping_options(tenant,id,name,country,currency,amount)
VALUES ('demo','dispatch','Dispatch','us','usd',400);

CREATE SEQUENCE market.retry_attempts;
CREATE SEQUENCE market.retry_exhausted;
GRANT USAGE ON market.retry_attempts, market.retry_exhausted TO shop;
CREATE FUNCTION market.inject_retry() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.request_key='cart-retry' THEN
        IF nextval('market.retry_attempts')=1 THEN
            RAISE EXCEPTION 'qualification serialization failure' USING ERRCODE='40001';
        END IF;
    ELSIF NEW.request_key='retry-exhausted' THEN
        PERFORM nextval('market.retry_exhausted');
        RAISE EXCEPTION 'qualification deadlock' USING ERRCODE='40P01';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER qualify_retry AFTER INSERT ON critical.commands
    FOR EACH ROW EXECUTE FUNCTION market.inject_retry();
