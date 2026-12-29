INSERT INTO market.products (tenant,id,title,unit_price,stock,metadata,unit_of_measure)
VALUES ('demo','miso','Miso',1200,22,'{"shelf":"east"}','jar'),
       ('second','miso','White miso',1000,9,'{}',NULL);

INSERT INTO market.variants (tenant,id,product_id,sku,title,unit_price,options,allow_backorder)
VALUES ('demo','miso-small','miso','MISO-S','Small jar',1300,'{"size":"small"}',true),
       ('second','miso-small','miso','MISO-S','White miso small jar',1100,'{"size":"small"}',false);

INSERT INTO market.variant_inventory (tenant,variant_id,inventory_item_id,required_quantity)
VALUES ('demo','miso-small','miso',1.5),('second','miso-small','miso',1.5);

INSERT INTO market.variant_prices (tenant,variant_id,currency_code,amount)
VALUES ('demo','miso-small','eur',1450),('demo','miso-small','usd',1310);

INSERT INTO market.pricelists (tenant,id,name,currency,price_type)
VALUES ('second','legacy-sale','Legacy sale','usd','sale');
INSERT INTO market.quantity_prices (tenant,variant_id,list_id,minimum,maximum,amount)
VALUES ('second','miso-small','legacy-sale',2,3,900);

INSERT INTO market.price_rules (tenant,id,rate_bps,minimum,cap,active)
VALUES ('demo','SPRING',5000,0,0,false),('second','SPRING',2000,1600,120,true);

INSERT INTO market.locations (tenant,id,name,country,address,metadata)
VALUES ('demo','east','East warehouse','us',
    '{"id":"east-address","address_1":"10 Example Way","country_code":"us","city":"Palo Alto"}',
    '{"pickup":false}'),('demo','west','West warehouse','us',NULL,NULL),
    ('second','east','East overflow','us',NULL,NULL);
INSERT INTO market.stock_levels (tenant,id,product,location,available,reserved,checkout_reserved,incoming)
VALUES ('demo','shelf-miso','miso','east',4.125,0,0,1.25),
       ('demo','west-miso','miso','west',3,0,0,0),
       ('second','shelf-miso','miso','east',7,1.5,1.5,0);

INSERT INTO market.taxonomy (tenant,id,kind,name,handle)
VALUES ('demo','pantry-shelf','category','Pantry shelf','pantry-shelf'),
       ('demo','umami','tag','Umami',NULL);
INSERT INTO market.taxonomy (tenant,id,kind,name,handle,parent_id)
VALUES ('demo','fermented','category','Fermented','fermented','pantry-shelf');
INSERT INTO market.catalog_links (tenant,product_id,kind,taxonomy_id)
VALUES ('demo','miso','category','fermented'),('demo','miso','tag','umami');

INSERT INTO market.customers (tenant,subject,email,metadata,first_name,created_at,updated_at)
VALUES ('demo','legacybuyer','legacybuyer@example.test','{"tier":"one"}','Legacy',
        '2026-10-01T00:00:00Z','2026-10-02T00:00:00Z');
INSERT INTO market.addresses (tenant,id,subject,name,first_name,last_name,line1,line2,city,state,postal,country,
    phone,is_default_shipping)
VALUES ('demo','address_legacy','legacybuyer','Legacy Buyer','Legacy','Buyer','1 Example Street','','Palo Alto',
        'CA','94301','us','',true);
INSERT INTO market.groups (tenant,id,name,metadata)
VALUES ('demo','legacy-club','Legacy Club','{"tier":"one"}');
INSERT INTO market.group_members (tenant,group_id,subject)
VALUES ('demo','legacy-club','legacybuyer');

INSERT INTO market.carts (tenant,id,subject,customer_subject,version,completed,email,shipping_address,quote,details)
VALUES ('demo','cart_11111111111111111111111111111111','legacybuyer','legacybuyer',4,true,
    'legacybuyer@example.test','{"country":"us","address":"1 Example Street"}',
    '{"currency":"usd","delivery":"ground","subtotal":2400,"discount":240,"tax":108,"shipping":300,"total":2568}',
    '{"country":"us","address":"1 Example Street","coupon":"SAVE10"}'),
    ('second','cart_22222222222222222222222222222222','legacybuyer',NULL,3,false,NULL,NULL,
    '{"currency":"usd","delivery":"ground","subtotal":1000,"discount":0,"tax":50,"shipping":300,"total":1350}',
    '{"country":"us","address":"2 Example Street","coupon":""}'),
    ('second','cart_33333333333333333333333333333333','legacybuyer',NULL,4,true,NULL,NULL,
    '{"currency":"usd","delivery":"ground","subtotal":1100,"discount":0,"tax":0,"shipping":300,"total":1400}',
    '{"country":"us","address":"2 Example Street","coupon":""}');

INSERT INTO market.lines (tenant,id,cart_id,product_id,quantity,variant_id,metadata)
VALUES ('demo','item_order','cart_11111111111111111111111111111111','miso',1,'miso-small','{"note":"wrapped"}'),
       ('demo','item_default','cart_11111111111111111111111111111111','miso',1,NULL,'{}'),
       ('second','item_cart','cart_22222222222222222222222222222222','miso',2,'miso-small','{}'),
       ('second','item_held','cart_33333333333333333333333333333333','miso',1,'miso-small','{}');
UPDATE market.carts SET price_snapshot='{"item_order":[1,1200,100,false],"item_default":[1,1200,0,false]}'
WHERE tenant='demo';
INSERT INTO market.orders (tenant,id,subject,status,payment,items,quote,currency,details)
SELECT tenant,id,subject,'delivered','pending',
    '[{"id":"item_order","product_id":"miso","title":"Historical miso","variant_id":"miso-small",
       "subtitle":"Historical small jar","quantity":1,"unit_price":1200,"discount":100,"metadata":{"note":"wrapped"}},
      {"product_id":"miso","title":"Historical standard miso","quantity":1,"unit_price":1200}]',quote,'usd',details
FROM market.carts WHERE completed AND tenant='demo'
UNION ALL
SELECT tenant,id,subject,'placed','pending',
    '[{"id":"item_held","product_id":"miso","title":"Held miso","variant_id":"miso-small",
       "subtitle":"Small jar","quantity":1,"unit_price":1100}]'::jsonb,quote,'usd',details
FROM market.carts WHERE completed AND tenant='second';

INSERT INTO market.checkout_holds (tenant,id,cart_id,line_id,product_id,location_id,quantity)
VALUES ('second','res_held','cart_33333333333333333333333333333333','item_held','miso','east',1.5);

INSERT INTO market.outbox (tenant,order_id,kind,created_at)
VALUES ('demo','cart_11111111111111111111111111111111','order.placed','2026-10-03T00:00:00Z'),
       ('demo','cart_11111111111111111111111111111111','order.shipped','2026-10-04T00:00:00Z'),
       ('demo','cart_11111111111111111111111111111111','order.delivered','2026-10-05T00:00:00Z'),
       ('second','cart_33333333333333333333333333333333','order.placed','2026-10-06T00:00:00Z');
INSERT INTO market.audit (tenant,subject,order_id,action,created_at)
VALUES ('demo','legacybuyer','cart_11111111111111111111111111111111','order.placed','2026-10-03T00:00:00Z');

-- The delivered variant used warehouse inventory when ordered. Its catalog
-- links were later removed, so checkout today would use the product counter.
DELETE FROM market.variant_inventory WHERE tenant='demo' AND variant_id='miso-small';

INSERT INTO market.payment_collections (tenant,id,cart_id,version,currency,amount,created_at)
VALUES ('demo','paycol_11111111111111111111111111111111','cart_11111111111111111111111111111111',3,'usd',2568,
        '2026-10-03T00:00:00Z');
INSERT INTO market.payment_sessions (tenant,id,collection_id,provider,status,created_at)
VALUES ('demo','paysess_11111111111111111111111111111111','paycol_11111111111111111111111111111111',
        'offline','pending','2026-10-03T00:00:00Z');
INSERT INTO market.payment_captures (tenant,id,session_id,collection_id,amount,currency,provider,created_at)
VALUES ('demo','paycap_11111111111111111111111111111111','paysess_11111111111111111111111111111111',
        'paycol_11111111111111111111111111111111',2568,'usd','offline','2026-10-03T00:01:00Z');
INSERT INTO market.refunds (tenant,id,order_id,session_id,amount,currency,reason,created_at)
VALUES ('demo','refund_11111111111111111111111111111111','cart_11111111111111111111111111111111',
        'paysess_11111111111111111111111111111111',568,'usd','Price correction','2026-10-05T00:01:00Z');
