# Admin parity inventory

The [native contract run](COVERAGE.md#native-http-contracts) exercises 518 direct declarations across 43 Admin specs. Native and historical selections overlap.

The [source checker](../upstream/check.mjs) counts literal test declarations under each feature’s Admin directory in [Medusa 2.25.6](https://github.com/medusajs/medusa/tree/099ee0fc6e36300f7b5d654fbfd157ab573014e9/integration-tests/http/__tests__). Each parameterized declaration counts once. Legacy cases are the unchanged bodies selected by the comparison suite.

## Inventory by feature

| Feature | Spec files | Declared examples | Legacy confirmed cases | Native bodies |
| --- | ---: | ---: | ---: | ---: |
| api-key | 2 | 19 | 0 | 0 |
| audit | 1 | 12 | 0 | 0 |
| auth | 5 | 66 | 0 | 0 |
| campaigns | 1 | 12 | 12 | 12 |
| cloud | 3 | 18 | 0 | 0 |
| collection | 1 | 10 | 10 | 10 |
| currency | 1 | 3 | 3 | 3 |
| customer | 2 | 17 | 12 | 12 |
| customer-group | 1 | 12 | 12 | 12 |
| draft-order | 3 | 49 | 0 | 31 |
| event | 2 | 13 | 0 | 0 |
| feature-flag | 1 | 2 | 1 | 1 |
| fulfillment | 3 | 9 | 2 | 7 |
| inventory | 2 | 36 | 2 | 29 |
| invite | 1 | 19 | 0 | 0 |
| layouts | 1 | 3 | 0 | 0 |
| loyalty | 3 | 29 | 0 | 0 |
| modules | 2 | 4 | 3 | 3 |
| notification | 1 | 5 | 0 | 1 |
| order | 8 | 101 | 0 | 27 |
| payment | 1 | 26 | 0 | 0 |
| payment-collection | 4 | 11 | 5 | 5 |
| price-list | 2 | 21 | 0 | 16 |
| price-preference | 1 | 8 | 3 | 8 |
| product | 7 | 141 | 6 | 97 |
| product-category | 1 | 35 | 33 | 33 |
| product-tag | 1 | 3 | 3 | 3 |
| product-type | 1 | 4 | 4 | 4 |
| promotions | 3 | 84 | 0 | 52 |
| rbac | 9 | 175 | 0 | 0 |
| region | 1 | 9 | 9 | 9 |
| reservations | 1 | 24 | 0 | 16 |
| sales-channel | 1 | 15 | 14 | 14 |
| shipping-option | 1 | 20 | 0 | 20 |
| shipping-option-type | 1 | 4 | 4 | 4 |
| shipping-profile | 1 | 1 | 1 | 1 |
| stock-location | 2 | 20 | 20 | 20 |
| store | 1 | 8 | 7 | 7 |
| tax-region | 1 | 5 | 4 | 4 |
| translation | 3 | 61 | 45 | 45 |
| upload | 2 | 5 | 0 | 0 |
| user | 1 | 37 | 0 | 6 |
| views | 3 | 15 | 0 | 5 |
| workflow-engine | 3 | 12 | 0 | 1 |
| **Total** | **96** | **1,183** | **215** | **518** |

The [manifest](../upstream/sources.json) and [confirmed suites](../upstream/confirmed.txt) cover 215 declarations in 26 files. The other 968 declarations have no selected legacy body. A zero in this column says nothing about whether the native API implements a feature.

## Native HTTP evidence and scope

The [additional native suites](../upstream/native/admin.txt) run against a copy of the initial database. They cover column settings, fulfillment sets, inventory, workflow management, promotions, shipping options, staff users and product variants.

The [draft-order suite](../upstream/parity/draft-order/) runs in a fresh database so its list and reservation counts start empty. Fifteen original cases cover creation, reads, changes, deletion, conversion with custom and catalog lines, shipping prices, reservation timing and item metadata. Ten [translation cases](../upstream/parity/draft-order-translation/) cover localized lines, shipping and tax labels. Six [calculated shipping cases](../upstream/parity/draft-order-calculated-shipping/) cover price changes during edits and after confirmation. The [stock checks](../native/checks/draft_stock.sql) verify how editing, cancellation and shipment affect reserved and on-hand stock.

Five [promotion limit management cases](../upstream/parity/promotion-limit-management/) check limited and unlimited creation, automatic promotion rejection, cart usage and limit increases. Seven more [limit cases](../upstream/parity/promotion-limit/) exercise redemption, limit changes and campaign budgets. The [checkout client](../upstream/native/checkout-client.mjs) supplies a quote, cart version and idempotency key. These seven cases pass with the client and remain outside the direct totals because checkout rejects requests without that evidence.

Sixteen [price-list cases](../upstream/parity/price-list/) and sixteen [reservation cases](../upstream/parity/reservations/) run with the original requests. Another price-list case and five reservation cases send literal percent signs in search queries. The [search client](../upstream/native/search-client.mjs) encodes those signs as `%25` for the six adapted checks. See [reproduction commands](../upstream/README.md#adapted-client-requests). Invite acceptance still depends on session handling.

Twenty [order read cases](../upstream/parity/order-read/) exercise display ID and address searches, paginated address expansion, equality and range filters, totals across field selections and the shipping option link. A local check compares the amount with the Store quote and limits the fields returned for addresses and payment sessions.

The [product catalog suite](../upstream/parity/product-catalog/) exercises 75 original declarations against a fresh catalog. They cover product lists and detail, variant filtering and kit availability, creation, price rules, image removal, metadata changes, deletion and handle reuse. The suite also checks kit membership, reservation conflicts, sales channels, option linking, value ordering nested variant updates and batch price preservation. Local checks cover publication, concurrent handle generation, rollback of a mixed product edit and Store filters after option changes.

The [price preference fixture](../upstream/parity/price-preference-crud/) covers creation with default tax settings, listing, filtering, updates and deletion. It seeds both `EUR` and `eur` to check that deleting a regional preference preserves both currency records.

The [order shipping suite](../upstream/parity/order-shipping/) checks destination matching and stock at each fulfillment location. The [order update suite](../upstream/parity/order-update/) adds an idempotency key to six upstream requests. A local check verifies rollback, replay and the addresses returned to the shopper.

The [order translation suite](../upstream/parity/order-translation/) checks product and variant labels, shipping names and tax descriptions after checkout. Six read cases count directly. The other six include Admin mutations that require a request key. Two local checks cover catalog changes, shopper reads, shipping tax and inclusive delivery prices.

Two [completed order cases](../upstream/parity/order-cancel-completed/) verify that cancellation returns a `not_allowed` error with return or refund guidance and preserves status and update time. The client adds an idempotency key for completion, so both cases count only in the adapted run.

The [route check](COVERAGE.md) matches all 409 Admin method and path pairs against the native inventory and HTTP dispatch log. The following tests exercise behavior in the native profile.

| Area | HTTP checks | Remaining difference |
| --- | --- | --- |
| Catalog | [Product search](../native/admin/catalog/products.blood) and [inventory](../native/admin/catalog/inventory.blood) | Nested projections and compound filters vary by endpoint. Inventory writes use the default response fields. |
| Customers | [Profiles](../native/admin/edits/customers.blood), [addresses](../native/admin/edits/addresses.blood) and [groups](../native/admin/edits/groups.blood) | Exports run synchronously. The host supplies identities. |
| Orders | [Filtered orders](../native/admin/orders/list.blood) and [ownership](../native/admin/orders/owner.blood) | Totals use minor units. Arbitrary relation traversal is unavailable. |
| Pricing | [Price lists](../native/admin/pricing/lists.blood), [campaigns](../native/admin/pricing/campaigns.blood) and [promotions](../native/admin/pricing/promos.blood) | Query operators and rule types differ by endpoint. |
| Fulfillment | [Shipping options](../native/admin/shipping/options.blood) | The fixture uses configured rates. Live carrier quotes remain outside the example. |
| Staff and operations | [Users](../native/admin/shipping/users.blood), [API keys](../native/admin/shipping/keys.blood) and [notifications](../native/admin/ops/notifications.blood) | The notification feed omits private worker records. Delivery tests use loopback receivers. |
