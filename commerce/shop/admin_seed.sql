INSERT INTO market.variants(tenant,id,product_id,sku,title,unit_price,options)
VALUES ('demo','large','tea','tea-large','Large',1500,'{"size":"large"}');
INSERT INTO market.locales(tenant,locale) VALUES ('demo','en-US');
INSERT INTO market.pricelists(tenant,id,name,currency) VALUES ('demo','spring','Spring','usd');
INSERT INTO market.prices(tenant,pricelist_id,product_id,price) VALUES ('demo','spring','tea',1000);
INSERT INTO market.warehouse(tenant,id,name,country) VALUES ('demo','west','West','us'), ('demo','east','East','us');
INSERT INTO market.locations(tenant,id,name,country) VALUES ('demo','west','West','us');
INSERT INTO market.groups(tenant,id,name) VALUES ('demo','club','Club');
INSERT INTO market.campaigns(tenant,id,title,rate_bps) VALUES ('demo','spring','Spring',100);
INSERT INTO market.zones(tenant,id,name,country,currency,rate) VALUES ('demo','home','Home','us','usd',500);
