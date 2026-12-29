INSERT INTO public.stock_location (id,name) VALUES ('loc_demo','Demo'), ('loc_second','Second');
INSERT INTO public.fulfillment_provider (id) VALUES ('manual_manual');
DO $$
BEGIN
    PERFORM shop.publish('demo','admin','','{"id":"tea","title":"Tea","unit_price":1200,"stock":100}');
    PERFORM shop.publish('demo','admin','','{"id":"mug","title":"Mug","unit_price":800,"stock":1}');
    PERFORM shop.publish('second','admin','','{"id":"tea","title":"Green tea","unit_price":900,"stock":5}');
END $$;
UPDATE public.product SET collection_id='pcol_pantry', type_id='ptyp_beverage' WHERE id='tea';
INSERT INTO public.product_category_product VALUES ('tea','pcat_drinks');
INSERT INTO public.product_tags VALUES ('tea','ptag_tea');
INSERT INTO public.product_option (id,title) VALUES ('opt_pack','Pack');
INSERT INTO public.product_option_value (id,value,option_id) VALUES ('opt_box','Box','opt_pack');
INSERT INTO public.product_product_option (id,product_id,product_option_id) VALUES ('po_tea','tea','opt_pack');
INSERT INTO public.product_product_option_value (id,product_product_option_id,product_option_value_id)
VALUES ('pov_box','po_tea','opt_box');
INSERT INTO public.return_reason (id,value,label,metadata) VALUES ('rr_damage','damage','Damaged','{"tenant":"demo"}');
