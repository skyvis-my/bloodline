# Checkout and saved address inputs

Run these commands from the repository root to regenerate the two strict JSON decoders.
The bounds count UTF-8 bytes after JSON decoding. A zero minimum allows an empty string
but still requires the field.

```sh
./bloodline-cli model --body-only --namespace admin.checkout --name Details \
  --field email:text_bytes:1:254 --field country:text_bytes:2:2 \
  --field address:text_bytes:1:512 --field coupon:text_bytes:0:64 \
  > examples/commerce/admin/cart/details_model.blood

./bloodline-cli model --body-only --namespace admin.addresses --name Address \
  --field name:text_bytes:1:256 --field line1:text_bytes:1:256 \
  --field line2:text_bytes:0:256 --field city:text_bytes:1:128 \
  --field state:text_bytes:0:128 --field postal:text_bytes:1:32 \
  --field country:text_bytes:2:2 --field phone:text_bytes:0:32 \
  > examples/commerce/admin/addresses/address_model.blood

sh examples/commerce/run.sh blood test admin/cart/checkout_tests.blood
sh examples/commerce/run.sh blood test admin/addresses
```

Keep domain checks in the parsers. [Checkout](cart/checkout.blood) applies the shared
email rule and rejects blank addresses. [Saved addresses](addresses/addresses.blood)
require lowercase country codes and reject whitespace-only fields, including optional lines.
