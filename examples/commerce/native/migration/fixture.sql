INSERT INTO market.products (tenant,id,title,unit_price,stock,metadata,unit_of_measure)
VALUES ('demo','miso','Miso',1200,22,'{"shelf":"east"}','jar'),
       ('second','miso','White miso',1000,9,'{}',NULL);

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
    '{"country":"us","address":"2 Example Street","coupon":""}');

INSERT INTO market.lines (tenant,id,cart_id,product_id,quantity)
VALUES ('demo','item_order','cart_11111111111111111111111111111111','miso',2),
       ('second','item_cart','cart_22222222222222222222222222222222','miso',1);
INSERT INTO market.orders (tenant,id,subject,status,payment,items,quote,currency,details)
SELECT tenant,id,subject,'delivered','pending',
    '[{"product_id":"miso","title":"Historical miso","quantity":2,"unit_price":1200}]',quote,'usd',details
FROM market.carts WHERE completed;

INSERT INTO market.outbox (tenant,order_id,kind,created_at)
VALUES ('demo','cart_11111111111111111111111111111111','order.placed','2026-10-03T00:00:00Z'),
       ('demo','cart_11111111111111111111111111111111','order.shipped','2026-10-04T00:00:00Z'),
       ('demo','cart_11111111111111111111111111111111','order.delivered','2026-10-05T00:00:00Z');
INSERT INTO market.audit (tenant,subject,order_id,action,created_at)
VALUES ('demo','legacybuyer','cart_11111111111111111111111111111111','order.placed','2026-10-03T00:00:00Z');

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
