# Declared request decoders

Run `blood run tests/contracts/model_test.blood` to compare every checked-in
commerce decoder with the output of its command below. The check also reports
any decoder missing a regeneration command.

Run these commands from the repository root to regenerate the strict JSON decoders.
The bounds count UTF-8 bytes after JSON decoding. A zero minimum allows an empty string
but still requires the field. A member the handler leaves unbounded carries the route's
2048-byte body ceiling, so the decoder refuses nothing the transport already admitted.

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

./bloodline-cli model --body-only --namespace admin.warehouse --name Warehouse \
  --field id:text_bytes:1:64 --field name:text_bytes:1:512 --field country:text_bytes:2:2 \
  > examples/commerce/admin/fulfillment/warehouse_model.blood

./bloodline-cli model --body-only --namespace admin.locations --name Location \
  --field id:text_bytes:1:64 --field name:text_bytes:1:512 --field country:text_bytes:2:2 \
  > examples/commerce/admin/fulfillment/location_model.blood

./bloodline-cli model --body-only --namespace admin.fulfillment --name Transition \
  --field status:text_bytes:0:32 \
  > examples/commerce/admin/fulfillment/transition_model.blood

./bloodline-cli model --body-only --namespace admin.shippingtypes --name Fresh \
  --field label:text_bytes:1:256 --field code:text_bytes:1:256 \
  --field description:text_bytes:0:4096:optional \
  > examples/commerce/admin/shipping/fresh_model.blood

./bloodline-cli model --body-only --namespace admin.shippingtypes --name Patch \
  --field label:text_bytes:1:256:optional --field code:text_bytes:1:256:optional \
  --field description:text_bytes:0:4096:optional \
  > examples/commerce/admin/shipping/patch_model.blood

./bloodline-cli model --body-only --namespace admin.returns --name Request \
  --field order_id:text_bytes:1:2048 --field reason:text_bytes:1:512 \
  > examples/commerce/admin/returns/request_model.blood

./bloodline-cli model --body-only --namespace admin.reasons --name Draft \
  --field value:text_bytes:1:64 --field label:text_bytes:1:128 \
  --field description:text_bytes:0:1024 \
  > examples/commerce/admin/returns/draft_model.blood

./bloodline-cli model --body-only --namespace admin.refundreasons --name Reason \
  --field id:text_bytes:1:64 --field label:text_bytes:1:128 \
  --field description:text_bytes:0:1024 \
  > examples/commerce/admin/returns/reason_model.blood

./bloodline-cli model --body-only --namespace admin.refundreasons --name Wording \
  --field label:text_bytes:1:128 --field description:text_bytes:0:1024 \
  > examples/commerce/admin/returns/wording_model.blood

./bloodline-cli model --body-only --namespace admin.refunds --name Refund \
  --field order_id:text_bytes:1:2048 --field amount:uint:1:9223372036854775807 \
  --field reason:text_bytes:1:512 \
  > examples/commerce/admin/returns/refund_model.blood

./bloodline-cli model --body-only --namespace admin.edits --name Edit \
  --field id:text_bytes:1:64 --field order_id:text_bytes:1:64 \
  --field requested:text_bytes:1:64 --field note:text_bytes:0:512 \
  > examples/commerce/admin/orders/edit_model.blood

./bloodline-cli model --body-only --namespace admin.transferflow --name Token \
  --field token:text_bytes:36:36 \
  > examples/commerce/admin/orders/token_model.blood

sh examples/commerce/run.sh blood test admin/cart/checkout_tests.blood
sh examples/commerce/run.sh blood test admin/addresses
sh examples/commerce/run.sh blood test admin/fulfillment admin/shipping/shippingtypes.blood
sh examples/commerce/run.sh blood test admin/returns admin/orders
```

Keep domain checks in the parsers. [Checkout](cart/checkout.blood) applies the shared
email rule and rejects blank addresses. [Saved addresses](addresses/addresses.blood)
require lowercase country codes and reject whitespace-only fields, including optional lines.
[Warehouses](fulfillment/warehouse.blood) and [locations](fulfillment/locations.blood) hold
the handle to the identifier rule and leave the country width to the region, since a shape
counts bytes and cannot name an alphabet. [Shipping types](shipping/shippingtypes.blood) keep
the blank label and code rule and the rule that an update names at least one member, which the
all-optional patch shape cannot state. [The transition](fulfillment/fulfillment.blood) bounds
the status at 32 bytes but leaves its minimum at zero, so an empty status still reaches the
machine and answers a bad leg with a conflict rather than a refusal of the body.
[Return requests](returns/returns.blood) and [refunds](returns/refunds.blood) trim their reason
and screen it for control characters, and a refund additionally needs a cart handle, which a
byte count cannot name. [Return reasons](returns/reasons.blood) keep the lowercase value rule
and reject a label that trims to nothing. [Refund reasons](returns/refundreasons.blood) keep
the one-segment id and the trimmed label for the filing and for the wording-only update.
[Order edits](orders/edits.blood) keep the two segment rules and the status list, and
[transfers](orders/transfers.blood) keep the digest format the issuer mints, since the shape
only pins the length.

Bodies a declared shape cannot describe stay hand-parsed, and the commands above do not cover
them. [Shipping rates](shipping/shippingadmin.blood) read numbers, and a shape accepts an
exponent where the handler wants canonical digits. [Provider configuration](fulfillment/fulfillmentcfg.blood)
carries a member named `type`, which the generator reserves. [Delivery](shipping/delivery.blood)
and [profiles](shipping/profiles.blood) keep keys and documents they do not name, which a strict
shape would refuse. A [fulfillment filing](fulfillment/fulfilladmin.blood), a
[label write](fulfillment/labelsadmin.blood) and a [rule batch](shipping/shippingrules.blood)
decide their members from the route or count across lanes, so no single object describes them.
[Locations](fulfillment/locations.blood) still read the raw document first to tell a filing from
a batch. [Draft orders](orders/drafts.blood) keep the line array as the bytes they store, which a
decoded struct would have to re-encode exactly, and their patch steps decide members from a key
allowlist. [Draft commands](orders/draft_commands.blood) read a stored document rather than a
request body, where a malformed one is an outage instead of a refusal.
