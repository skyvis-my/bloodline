# Admin and Medusa 2.25.8 route coverage

This inventory compares [Medusa’s published package](https://www.npmjs.com/package/@medusajs/medusa/v/2.25.6) with [Admin registrations](../admin/routes.blood) and [admin registrations](../admin/admin/adminroutes.blood). It counts exported GET, POST, DELETE, PUT and PATCH handlers in dist/api/{store,admin}/**/route.js, replacing path parameter names with :id. It includes conditional routes. A match only establishes that Admin registers the same method and path. No SDK or response schema equivalence is implied.

Admin uses authenticated tenant identities, minor-unit amounts, an application-defined region, one shipping option, versioned cart quotes and pending offline payments. The [integration client](../storefront/verify.blood) checks list access and selected workflows. The [benchmark](BENCHMARK.md) exercises a single checkout journey.

The [currency module suite](../upstream/currency/currency-module.test.mjs) covers 11 original service examples per server and compares fractional rounding. JavaScript link configuration and undefined service arguments remain outside this adapter.

Separately, the [region module suite](../upstream/regions/region-module.test.mjs) exercises 11 original examples per server through adapters and compares country metadata across both implementations.

The [upstream suite](../upstream/README.md) checks 311 original Medusa examples (310 test bodies) against both servers. They come from sixteen Store and twenty-six Admin spec files. All eighteen Admin stock-location cases, all twelve customer-group cases, all ten Admin collection cases and all examples in the Store cart allowed-fields, cart line ownership, region, store locale, product variant, product tag, type, collection and category specs run. Admin supports a default channel set per tenant and per-key scopes on Store products, variants and carts. Legacy unscoped products remain public until assigned to a channel. The nested product creation path accepts up to 16 option dimensions and 64 distinct variant combinations within the request size limit. Each variant has a USD price and shares its product’s inventory tracking flag with a separate backorder setting. Variant links can select independent stock or shared components. The bearer identity still selects the tenant. A publishable ID alone cannot authenticate a shopper. General field selection and metadata editing still have gaps. No percentage of behavioral parity is inferred from these cases.

| Medusa HTTP scope | Spec files represented | Original declarations exercised |
|---|---:|---:|
| Store | 16 / 29 | 95 / 383 |
| Admin | 26 / 96 | 215 / 1,183 |

The [source check](../upstream/check.mjs) matches the file and line of each excerpt against literal `it(`, `test(`, `it.each(` and `test.each(` declarations at the start of lines in the pinned HTTP specs. A parameterized declaration counts once. Dynamic registrations and skipped declarations can differ from what a test runner discovers. These counts exclude module unit tests and custom Admin checks.

The native Store catalog suite adds 70 GitHub-pinned product cases. Together with the eight paired channel cases, they cover all 78 declarations in the [Store product spec](https://github.com/medusajs/medusa/blob/099ee0fc6e36300f7b5d654fbfd157ab573014e9/integration-tests/http/__tests__/product/store/product.spec.ts). Run `sh examples/commerce/run.sh native contracts catalog-store` and the default `sh examples/commerce/run.sh native contracts` from the repository root. The source checker counts native cases separately until they pass against both servers.

Inventory reads use the selected sales channel or the sole channel on the publishable key. For kits, each component limits availability according to the available stock at linked locations and the quantity needed per kit. Region and cart context select the currency for product prices. The applicable tax preference depends on whether each price uses a regional rule or a currency default. This matters when a currency sale discounts a regional price.

The route audit compared the installed Medusa 2.25.6 exports with Admin registrations. The [2.25.8 release](https://github.com/medusajs/medusa/compare/v2.25.6...v2.25.8) adds the variant image list. The example registers all 465 method and path pairs plus 48 local operations. The schema and confirmed behavior tests remain pinned to 2.25.6. The tables below track registration only.

[Admin integration cases](../storefront/admin/admin_modules.blood) exercise catalog variants, option values, audit entries, scoped addresses, inventory, service zones, campaign links, group membership, translation batches, payment capture, refund requests and versioned claim and exchange transitions, item batches and shipping changes. [Database checks](../storefront/sql/evidence.sql) verify the resulting writes and rollback behavior.

## Module support

This groups the module entry points shipped under Medusa 2.25.6 dist/modules by capability. A registry supports storing and retrieving configuration. It does not imply that checkout automatically applies those settings.

| Module family | Admin behavior | Remaining difference |
|---|---|---|
| Product, link modules, search, index | Products, variants, options, tenant taxonomy, membership links and PostgreSQL search | Admin search spans products, orders and customers. The product index supports synchronous rebuilds and deletion. General cross-module queries remain incomplete. |
| Cart, pricing, promotion, currency | Versioned carts, quotes, discounts, promotion rules, campaigns, USD quantity tiers, scheduled group sales, regional price overrides, sale comparison prices and a searchable 128-entry Admin currency catalog | Store product reads select currency by region. Quantity tiers, rule stacking and promotion workflows still have gaps. |
| Customer, user, auth, API key, RBAC | Guest profile creation, metadata patches, address expansion, groups, user directory, invite redemption, scoped roles, provider links, publishable keys and an application identity hook | The host manages login, password changes and invite delivery. Staff authorization still uses the application admin flag. |
| Store, settings, region, translation, tax | Store and region registries, store-specific locale lists, translations, tax rates and configured tax calculation | No automatic localization or regional tax provider selection |
| Stock location, inventory, sales channel | Single and batch location creation, address edits, inventory records, stock reservations, location levels, product channel memberships | Whole cart line counts with fractional components. Linked variants can backorder at a channel warehouse. Partial shipment allocation remains open |
| Order, fulfillment | Orders, transfers, fulfillment transitions, returns, draft editing and conversion, claims, exchanges, shipping configuration | Requests can be submitted, withdrawn or cancelled. Partial item handling, carrier integration and settlement remain incomplete. |
| Payment | Version-bound collections and sessions, regional provider validation, client data merging, pending offline payments, capture records, refund requests capped against captured amounts on the session route | No Stripe or Adyen settlement, provider callbacks or refund execution |
| Audit, event bus, notification, workflows | Transaction journal, addressable audit entries, outbox queue and summary, notification queue, command replay, event inspection and durable order reviews | No general workflow engine, subscriber delivery or external notification provider |
| File | Tenant-scoped text uploads, one-use upload grants, staged product imports and CSV or JSON exports | No multipart binary storage or S3 backend |
| Locking, cache, analytics | PostgreSQL transaction locks and unique constraints | No equivalent Redis services or analytics provider |

## How to interpret the checks

The checkout benchmark runs against a real Medusa server. Its timing covers the guest shopping journey. The wider [HTTP suite](../storefront/verify.blood) tests Admin against its own expected responses and database invariants. It does not replay every case on Medusa. A registered path therefore gives no guarantee that a Medusa SDK call will work unchanged.

- [Order review](../storefront/checks/review_checks.blood) exercises a durable waiting step, success, failure, cancellation and retry of blocked compensation. The subscription routes send a finite event stream. Reconnect with Last-Event-ID to resume. Admin registers only the order-review workflow.
- [Staff accounts](../storefront/admin/staffroles.blood) can receive a five-minute opaque reset grant for a linked emailpass identity. A trusted identity adapter must consume it in the credential update transaction with market.consume_reset. The adapter owns password storage. Medusa expects its own token format.
- [Imports](../storefront/catalog/productimport.blood) and [exports](../storefront/operations/dataexports.blood) use bounded text artifacts and synchronous transactions. External storage, large asynchronous jobs and remote workers remain outside this example.
- [Extension evidence](../storefront/sql/extension_evidence.sql) checks the committed order edit against the original checkout snapshot and looks for missing command journals after the second HTTP phase.

## Behavior differences

- Product search accepts q, limit and offset. General field selection, expansion and Medusa filter syntax are incomplete. Taxonomy and channel membership endpoints manage product associations. Their query and projection formats differ from Medusa.
- A customer must already have an identity. Linking a cart requires ownership. Addresses and coupon updates use Admin request bodies. A single coupon can follow automatic buy-get discounts. The supported automatic method grants one free unit per eligible gift product. The cheapest eligible variant receives the discount once across all lines for the gift product. General promotion stacking remains a gap.
- Product option reads merge explicit declarations with stored variants. Option titles are handles. Renaming an option or replacing all values via the update route is unsupported. Unlinked variants share a product balance. Linked variants use location stock and restrict allocation to the selected sales channel when present.
- Hosted checkout records offline payment intent. It has no external gateway settlement, provider webhooks or delivery workers. Credit issuance does not apply credit at checkout.
- Administrative requests such as exchanges, refunds, claims and drafts have partial lifecycle support. Price lists, tax regions and shipping profiles are registries. Storefront pricing still uses the configured currency, tax and delivery policy.
- The full Medusa Admin workflow engine, plugins, authentication providers and dashboard are outside the implemented surface.

## store

55 of 55 method and path pairs match.

| Method and path | Admin route |
|---|---|
| `DELETE store/carts/:id/line-items/:id` | Present |
| `DELETE store/carts/:id/promotions` | Present |
| `DELETE store/customers/me/addresses/:id` | Present |
| `GET store/carts/:id` | Present |
| `GET store/collections` | Present |
| `GET store/collections/:id` | Present |
| `GET store/currencies` | Present |
| `GET store/currencies/:id` | Present |
| `GET store/customers/me` | Present |
| `GET store/customers/me/addresses` | Present |
| `GET store/customers/me/addresses/:id` | Present |
| `GET store/locales` | Present |
| `GET store/orders` | Present |
| `GET store/orders/:id` | Present |
| `GET store/payment-providers` | Present |
| `GET store/product-categories` | Present |
| `GET store/product-categories/:id` | Present |
| `GET store/product-options` | Present |
| `GET store/product-options/:id` | Present |
| `GET store/product-tags` | Present |
| `GET store/product-tags/:id` | Present |
| `GET store/product-types` | Present |
| `GET store/product-types/:id` | Present |
| `GET store/product-variants` | Present |
| `GET store/product-variants/:id` | Present |
| `GET store/products` | Present |
| `GET store/products/:id` | Present |
| `GET store/regions` | Present |
| `GET store/regions/:id` | Present |
| `GET store/return-reasons` | Present |
| `GET store/return-reasons/:id` | Present |
| `GET store/shipping-options` | Present |
| `POST store/carts` | Present |
| `POST store/carts/:id` | Present |
| `POST store/carts/:id/complete` | Present |
| `POST store/carts/:id/customer` | Present |
| `POST store/carts/:id/line-items` | Present |
| `POST store/carts/:id/line-items/:id` | Present |
| `POST store/carts/:id/promotions` | Present |
| `POST store/carts/:id/shipping-methods` | Present |
| `POST store/carts/:id/taxes` | Present |
| `POST store/customers` | Present |
| `POST store/customers/me` | Present |
| `POST store/customers/me/addresses` | Present |
| `POST store/customers/me/addresses/:id` | Present |
| `POST store/orders/:id/transfer/accept` | Present |
| `POST store/orders/:id/transfer/cancel` | Present |
| `POST store/orders/:id/transfer/decline` | Present |
| `POST store/orders/:id/transfer/request` | Present |
| `POST store/payment-collections` | Present |
| `POST store/payment-collections/:id/payment-sessions` | Present |
| `POST store/payment-collections/:id/payment-sessions/:id` | Present |
| `POST store/returns` | Present |
| `POST store/search` | Present |
| `POST store/shipping-options/:id/calculate` | Present |

## admin

410 of 410 method and path pairs match.

| Method and path | Admin route |
|---|---|
| `DELETE admin/api-keys/:id` | Present |
| `DELETE admin/campaigns/:id` | Present |
| `DELETE admin/claims/:id/claim-items/:id` | Present |
| `DELETE admin/claims/:id/inbound/items/:id` | Present |
| `DELETE admin/claims/:id/inbound/shipping-method/:id` | Present |
| `DELETE admin/claims/:id/outbound/items/:id` | Present |
| `DELETE admin/claims/:id/outbound/shipping-method/:id` | Present |
| `DELETE admin/claims/:id/request` | Present |
| `DELETE admin/collections/:id` | Present |
| `DELETE admin/customer-groups/:id` | Present |
| `DELETE admin/customers/:id` | Present |
| `DELETE admin/customers/:id/addresses/:id` | Present |
| `DELETE admin/draft-orders/:id` | Present |
| `DELETE admin/draft-orders/:id/edit` | Present |
| `DELETE admin/draft-orders/:id/edit/items/:id` | Present |
| `DELETE admin/draft-orders/:id/edit/promotions` | Present |
| `DELETE admin/draft-orders/:id/edit/shipping-methods/:id` | Present |
| `DELETE admin/draft-orders/:id/edit/shipping-methods/method/:id` | Present |
| `DELETE admin/exchanges/:id/inbound/items/:id` | Present |
| `DELETE admin/exchanges/:id/inbound/shipping-method/:id` | Present |
| `DELETE admin/exchanges/:id/outbound/items/:id` | Present |
| `DELETE admin/exchanges/:id/outbound/shipping-method/:id` | Present |
| `DELETE admin/exchanges/:id/request` | Present |
| `DELETE admin/fulfillment-sets/:id` | Present |
| `DELETE admin/fulfillment-sets/:id/service-zones/:id` | Present |
| `DELETE admin/inventory-items/:id` | Present |
| `DELETE admin/inventory-items/:id/location-levels/:id` | Present |
| `DELETE admin/invites/:id` | Present |
| `DELETE admin/layouts/:id/configuration` | Present |
| `DELETE admin/order-edits/:id` | Present |
| `DELETE admin/order-edits/:id/items/:id` | Present |
| `DELETE admin/order-edits/:id/shipping-method/:id` | Present |
| `DELETE admin/payment-collections/:id` | Present |
| `DELETE admin/price-lists/:id` | Present |
| `DELETE admin/price-preferences/:id` | Present |
| `DELETE admin/product-categories/:id` | Present |
| `DELETE admin/product-options/:id` | Present |
| `DELETE admin/product-options/:id/values/:id` | Present |
| `DELETE admin/product-tags/:id` | Present |
| `DELETE admin/product-types/:id` | Present |
| `DELETE admin/products/:id` | Present |
| `DELETE admin/products/:id/variants/:id` | Present |
| `DELETE admin/products/:id/variants/:id/inventory-items/:id` | Present |
| `DELETE admin/promotions/:id` | Present |
| `DELETE admin/property-labels/:id` | Present |
| `DELETE admin/refund-reasons/:id` | Present |
| `DELETE admin/regions/:id` | Present |
| `DELETE admin/reservations/:id` | Present |
| `DELETE admin/return-reasons/:id` | Present |
| `DELETE admin/returns/:id/dismiss-items/:id` | Present |
| `DELETE admin/returns/:id/receive` | Present |
| `DELETE admin/returns/:id/receive-items/:id` | Present |
| `DELETE admin/returns/:id/request` | Present |
| `DELETE admin/returns/:id/request-items/:id` | Present |
| `DELETE admin/returns/:id/shipping-method/:id` | Present |
| `DELETE admin/sales-channels/:id` | Present |
| `DELETE admin/search-indexes/:id` | Present |
| `DELETE admin/shipping-option-types/:id` | Present |
| `DELETE admin/shipping-options/:id` | Present |
| `DELETE admin/shipping-profiles/:id` | Present |
| `DELETE admin/stock-locations/:id` | Present |
| `DELETE admin/tax-rates/:id` | Present |
| `DELETE admin/tax-rates/:id/rules/:id` | Present |
| `DELETE admin/tax-regions/:id` | Present |
| `DELETE admin/uploads/:id` | Present |
| `DELETE admin/users/:id` | Present |
| `DELETE admin/users/:id/roles` | Present |
| `DELETE admin/users/:id/roles/:id` | Present |
| `DELETE admin/views/:id/configurations/:id` | Present |
| `GET admin/api-keys` | Present |
| `GET admin/api-keys/:id` | Present |
| `GET admin/audit-logs` | Present |
| `GET admin/audit-logs/:id` | Present |
| `GET admin/campaigns` | Present |
| `GET admin/campaigns/:id` | Present |
| `GET admin/claims` | Present |
| `GET admin/claims/:id` | Present |
| `GET admin/collections` | Present |
| `GET admin/collections/:id` | Present |
| `GET admin/currencies` | Present |
| `GET admin/currencies/:id` | Present |
| `GET admin/customer-groups` | Present |
| `GET admin/customer-groups/:id` | Present |
| `GET admin/customers` | Present |
| `GET admin/customers/:id` | Present |
| `GET admin/customers/:id/addresses` | Present |
| `GET admin/customers/:id/addresses/:id` | Present |
| `GET admin/draft-orders` | Present |
| `GET admin/draft-orders/:id` | Present |
| `GET admin/events/delivered` | Present |
| `GET admin/events/delivered/:id` | Present |
| `GET admin/events/delivered/:id/payload` | Present |
| `GET admin/events/failed` | Present |
| `GET admin/events/failed/:id` | Present |
| `GET admin/events/failed/:id/payload` | Present |
| `GET admin/events/queue` | Present |
| `GET admin/events/subscribers` | Present |
| `GET admin/events/summary` | Present |
| `GET admin/exchanges` | Present |
| `GET admin/exchanges/:id` | Present |
| `GET admin/feature-flags` | Present |
| `GET admin/fulfillment-providers` | Present |
| `GET admin/fulfillment-providers/:id/options` | Present |
| `GET admin/fulfillment-sets/:id/service-zones/:id` | Present |
| `GET admin/index/details` | Present |
| `GET admin/inventory-items` | Present |
| `GET admin/inventory-items/:id` | Present |
| `GET admin/inventory-items/:id/location-levels` | Present |
| `GET admin/invites` | Present |
| `GET admin/invites/:id` | Present |
| `GET admin/layouts/:id/configuration` | Present |
| `GET admin/layouts/configurations` | Present |
| `GET admin/locales` | Present |
| `GET admin/locales/:id` | Present |
| `GET admin/modules` | Present |
| `GET admin/notifications` | Present |
| `GET admin/notifications/:id` | Present |
| `GET admin/orders` | Present |
| `GET admin/orders/:id` | Present |
| `GET admin/orders/:id/changes` | Present |
| `GET admin/orders/:id/line-items` | Present |
| `GET admin/orders/:id/preview` | Present |
| `GET admin/orders/:id/shipping-options` | Present |
| `GET admin/payments` | Present |
| `GET admin/payments/:id` | Present |
| `GET admin/payments/payment-providers` | Present |
| `GET admin/plugins` | Present |
| `GET admin/price-lists` | Present |
| `GET admin/price-lists/:id` | Present |
| `GET admin/price-lists/:id/prices` | Present |
| `GET admin/price-preferences` | Present |
| `GET admin/price-preferences/:id` | Present |
| `GET admin/product-categories` | Present |
| `GET admin/product-categories/:id` | Present |
| `GET admin/product-options` | Present |
| `GET admin/product-options/:id` | Present |
| `GET admin/product-options/:id/values` | Present |
| `GET admin/product-options/:id/values/:id` | Present |
| `GET admin/product-tags` | Present |
| `GET admin/product-tags/:id` | Present |
| `GET admin/product-types` | Present |
| `GET admin/product-types/:id` | Present |
| `GET admin/product-variants` | Present |
| `GET admin/products` | Present |
| `GET admin/products/:id` | Present |
| `GET admin/products/:id/options` | Present |
| `GET admin/products/:id/variants` | Present |
| `GET admin/products/:id/variants/:id` | Present |
| `GET admin/products/:id/variants/:id/images` | Present |
| `GET admin/promotions` | Present |
| `GET admin/promotions/:id` | Present |
| `GET admin/promotions/:id/:id` | Present |
| `GET admin/promotions/rule-attribute-options/:id` | Present |
| `GET admin/promotions/rule-value-options/:id/:id` | Present |
| `GET admin/property-labels` | Present |
| `GET admin/property-labels/:id` | Present |
| `GET admin/refund-reasons` | Present |
| `GET admin/refund-reasons/:id` | Present |
| `GET admin/regions` | Present |
| `GET admin/regions/:id` | Present |
| `GET admin/reservations` | Present |
| `GET admin/reservations/:id` | Present |
| `GET admin/return-reasons` | Present |
| `GET admin/return-reasons/:id` | Present |
| `GET admin/returns` | Present |
| `GET admin/returns/:id` | Present |
| `GET admin/sales-channels` | Present |
| `GET admin/sales-channels/:id` | Present |
| `GET admin/search` | Present |
| `GET admin/search-indexes` | Present |
| `GET admin/shipping-option-types` | Present |
| `GET admin/shipping-option-types/:id` | Present |
| `GET admin/shipping-options` | Present |
| `GET admin/shipping-options/:id` | Present |
| `GET admin/shipping-profiles` | Present |
| `GET admin/shipping-profiles/:id` | Present |
| `GET admin/stock-locations` | Present |
| `GET admin/stock-locations/:id` | Present |
| `GET admin/stores` | Present |
| `GET admin/stores/:id` | Present |
| `GET admin/tax-providers` | Present |
| `GET admin/tax-rates` | Present |
| `GET admin/tax-rates/:id` | Present |
| `GET admin/tax-regions` | Present |
| `GET admin/tax-regions/:id` | Present |
| `GET admin/translations` | Present |
| `GET admin/translations/entities` | Present |
| `GET admin/translations/settings` | Present |
| `GET admin/translations/statistics` | Present |
| `GET admin/uploads/:id` | Present |
| `GET admin/users` | Present |
| `GET admin/users/:id` | Present |
| `GET admin/users/:id/auth-providers` | Present |
| `GET admin/users/:id/roles` | Present |
| `GET admin/users/me` | Present |
| `GET admin/views/:id/columns` | Present |
| `GET admin/views/:id/configurations` | Present |
| `GET admin/views/:id/configurations/:id` | Present |
| `GET admin/views/:id/configurations/active` | Present |
| `GET admin/views/entities` | Present |
| `GET admin/workflows-executions` | Present |
| `GET admin/workflows-executions/:id` | Present |
| `GET admin/workflows-executions/:id/:id` | Present |
| `GET admin/workflows-executions/:id/:id/subscribe` | Present |
| `GET admin/workflows-executions/:id/subscribe` | Present |
| `POST admin/api-keys` | Present |
| `POST admin/api-keys/:id` | Present |
| `POST admin/api-keys/:id/revoke` | Present |
| `POST admin/api-keys/:id/sales-channels` | Present |
| `POST admin/campaigns` | Present |
| `POST admin/campaigns/:id` | Present |
| `POST admin/campaigns/:id/promotions` | Present |
| `POST admin/claims` | Present |
| `POST admin/claims/:id/cancel` | Present |
| `POST admin/claims/:id/claim-items` | Present |
| `POST admin/claims/:id/claim-items/:id` | Present |
| `POST admin/claims/:id/inbound/items` | Present |
| `POST admin/claims/:id/inbound/items/:id` | Present |
| `POST admin/claims/:id/inbound/shipping-method` | Present |
| `POST admin/claims/:id/inbound/shipping-method/:id` | Present |
| `POST admin/claims/:id/outbound/items` | Present |
| `POST admin/claims/:id/outbound/items/:id` | Present |
| `POST admin/claims/:id/outbound/shipping-method` | Present |
| `POST admin/claims/:id/outbound/shipping-method/:id` | Present |
| `POST admin/claims/:id/request` | Present |
| `POST admin/collections` | Present |
| `POST admin/collections/:id` | Present |
| `POST admin/collections/:id/products` | Present |
| `POST admin/customer-groups` | Present |
| `POST admin/customer-groups/:id` | Present |
| `POST admin/customer-groups/:id/customers` | Present |
| `POST admin/customers` | Present |
| `POST admin/customers/:id` | Present |
| `POST admin/customers/:id/addresses` | Present |
| `POST admin/customers/:id/addresses/:id` | Present |
| `POST admin/customers/:id/customer-groups` | Present |
| `POST admin/customers/export` | Present |
| `POST admin/draft-orders` | Present |
| `POST admin/draft-orders/:id` | Present |
| `POST admin/draft-orders/:id/convert-to-order` | Present |
| `POST admin/draft-orders/:id/edit` | Present |
| `POST admin/draft-orders/:id/edit/confirm` | Present |
| `POST admin/draft-orders/:id/edit/items` | Present |
| `POST admin/draft-orders/:id/edit/items/:id` | Present |
| `POST admin/draft-orders/:id/edit/items/item/:id` | Present |
| `POST admin/draft-orders/:id/edit/promotions` | Present |
| `POST admin/draft-orders/:id/edit/request` | Present |
| `POST admin/draft-orders/:id/edit/shipping-methods` | Present |
| `POST admin/draft-orders/:id/edit/shipping-methods/:id` | Present |
| `POST admin/draft-orders/:id/edit/shipping-methods/method/:id` | Present |
| `POST admin/events/failed/discard` | Present |
| `POST admin/events/failed/retry` | Present |
| `POST admin/events/failed/retry/preview` | Present |
| `POST admin/exchanges` | Present |
| `POST admin/exchanges/:id/cancel` | Present |
| `POST admin/exchanges/:id/inbound/items` | Present |
| `POST admin/exchanges/:id/inbound/items/:id` | Present |
| `POST admin/exchanges/:id/inbound/shipping-method` | Present |
| `POST admin/exchanges/:id/inbound/shipping-method/:id` | Present |
| `POST admin/exchanges/:id/outbound/items` | Present |
| `POST admin/exchanges/:id/outbound/items/:id` | Present |
| `POST admin/exchanges/:id/outbound/shipping-method` | Present |
| `POST admin/exchanges/:id/outbound/shipping-method/:id` | Present |
| `POST admin/exchanges/:id/request` | Present |
| `POST admin/fulfillment-sets/:id/service-zones` | Present |
| `POST admin/fulfillment-sets/:id/service-zones/:id` | Present |
| `POST admin/fulfillments` | Present |
| `POST admin/fulfillments/:id/cancel` | Present |
| `POST admin/fulfillments/:id/shipment` | Present |
| `POST admin/index/sync` | Present |
| `POST admin/inventory-items` | Present |
| `POST admin/inventory-items/:id` | Present |
| `POST admin/inventory-items/:id/location-levels` | Present |
| `POST admin/inventory-items/:id/location-levels/:id` | Present |
| `POST admin/inventory-items/:id/location-levels/batch` | Present |
| `POST admin/inventory-items/export` | Present |
| `POST admin/inventory-items/location-levels/batch` | Present |
| `POST admin/invites` | Present |
| `POST admin/invites/:id/resend` | Present |
| `POST admin/invites/accept` | Present |
| `POST admin/layouts/:id/configuration` | Present |
| `POST admin/order-changes/:id` | Present |
| `POST admin/order-edits` | Present |
| `POST admin/order-edits/:id/confirm` | Present |
| `POST admin/order-edits/:id/items` | Present |
| `POST admin/order-edits/:id/items/:id` | Present |
| `POST admin/order-edits/:id/items/item/:id` | Present |
| `POST admin/order-edits/:id/request` | Present |
| `POST admin/order-edits/:id/shipping-method` | Present |
| `POST admin/order-edits/:id/shipping-method/:id` | Present |
| `POST admin/orders/:id` | Present |
| `POST admin/orders/:id/archive` | Present |
| `POST admin/orders/:id/cancel` | Present |
| `POST admin/orders/:id/complete` | Present |
| `POST admin/orders/:id/credit-lines` | Present |
| `POST admin/orders/:id/fulfillments` | Present |
| `POST admin/orders/:id/fulfillments/:id/cancel` | Present |
| `POST admin/orders/:id/fulfillments/:id/mark-as-delivered` | Present |
| `POST admin/orders/:id/fulfillments/:id/shipments` | Present |
| `POST admin/orders/:id/payment-sessions/authorize` | Present |
| `POST admin/orders/:id/transfer` | Present |
| `POST admin/orders/:id/transfer/cancel` | Present |
| `POST admin/orders/:id/transfer/guest` | Present |
| `POST admin/orders/export` | Present |
| `POST admin/payment-collections` | Present |
| `POST admin/payment-collections/:id/mark-as-paid` | Present |
| `POST admin/payment-collections/:id/payment-sessions` | Present |
| `POST admin/payments/:id/capture` | Present |
| `POST admin/payments/:id/refund` | Present |
| `POST admin/price-lists` | Present |
| `POST admin/price-lists/:id` | Present |
| `POST admin/price-lists/:id/prices/batch` | Present |
| `POST admin/price-lists/:id/products` | Present |
| `POST admin/price-preferences` | Present |
| `POST admin/price-preferences/:id` | Present |
| `POST admin/product-categories` | Present |
| `POST admin/product-categories/:id` | Present |
| `POST admin/product-categories/:id/products` | Present |
| `POST admin/product-options` | Present |
| `POST admin/product-options/:id` | Present |
| `POST admin/product-options/:id/values/:id` | Present |
| `POST admin/product-tags` | Present |
| `POST admin/product-tags/:id` | Present |
| `POST admin/product-types` | Present |
| `POST admin/product-types/:id` | Present |
| `POST admin/products` | Present |
| `POST admin/products/:id` | Present |
| `POST admin/products/:id/images/:id/variants/batch` | Present |
| `POST admin/products/:id/options/batch` | Present |
| `POST admin/products/:id/variants` | Present |
| `POST admin/products/:id/variants/:id` | Present |
| `POST admin/products/:id/variants/:id/images/batch` | Present |
| `POST admin/products/:id/variants/:id/inventory-items` | Present |
| `POST admin/products/:id/variants/:id/inventory-items/:id` | Present |
| `POST admin/products/:id/variants/batch` | Present |
| `POST admin/products/:id/variants/inventory-items/batch` | Present |
| `POST admin/products/batch` | Present |
| `POST admin/products/export` | Present |
| `POST admin/products/import` | Present |
| `POST admin/products/import/:id/confirm` | Present |
| `POST admin/products/imports` | Present |
| `POST admin/products/imports/:id/confirm` | Present |
| `POST admin/promotions` | Present |
| `POST admin/promotions/:id` | Present |
| `POST admin/promotions/:id/buy-rules/batch` | Present |
| `POST admin/promotions/:id/rules/batch` | Present |
| `POST admin/promotions/:id/target-rules/batch` | Present |
| `POST admin/property-labels` | Present |
| `POST admin/property-labels/:id` | Present |
| `POST admin/property-labels/batch` | Present |
| `POST admin/refund-reasons` | Present |
| `POST admin/refund-reasons/:id` | Present |
| `POST admin/regions` | Present |
| `POST admin/regions/:id` | Present |
| `POST admin/reservations` | Present |
| `POST admin/reservations/:id` | Present |
| `POST admin/return-reasons` | Present |
| `POST admin/return-reasons/:id` | Present |
| `POST admin/returns` | Present |
| `POST admin/returns/:id` | Present |
| `POST admin/returns/:id/cancel` | Present |
| `POST admin/returns/:id/dismiss-items` | Present |
| `POST admin/returns/:id/dismiss-items/:id` | Present |
| `POST admin/returns/:id/receive` | Present |
| `POST admin/returns/:id/receive-items` | Present |
| `POST admin/returns/:id/receive-items/:id` | Present |
| `POST admin/returns/:id/receive/confirm` | Present |
| `POST admin/returns/:id/request` | Present |
| `POST admin/returns/:id/request-items` | Present |
| `POST admin/returns/:id/request-items/:id` | Present |
| `POST admin/returns/:id/shipping-method` | Present |
| `POST admin/returns/:id/shipping-method/:id` | Present |
| `POST admin/sales-channels` | Present |
| `POST admin/sales-channels/:id` | Present |
| `POST admin/sales-channels/:id/products` | Present |
| `POST admin/search-indexes/:id/reindex` | Present |
| `POST admin/shipping-option-types` | Present |
| `POST admin/shipping-option-types/:id` | Present |
| `POST admin/shipping-options` | Present |
| `POST admin/shipping-options/:id` | Present |
| `POST admin/shipping-options/:id/rules/batch` | Present |
| `POST admin/shipping-profiles` | Present |
| `POST admin/shipping-profiles/:id` | Present |
| `POST admin/stock-locations` | Present |
| `POST admin/stock-locations/:id` | Present |
| `POST admin/stock-locations/:id/fulfillment-providers` | Present |
| `POST admin/stock-locations/:id/fulfillment-sets` | Present |
| `POST admin/stock-locations/:id/sales-channels` | Present |
| `POST admin/stores/:id` | Present |
| `POST admin/tax-rates` | Present |
| `POST admin/tax-rates/:id` | Present |
| `POST admin/tax-rates/:id/rules` | Present |
| `POST admin/tax-regions` | Present |
| `POST admin/tax-regions/:id` | Present |
| `POST admin/translations/batch` | Present |
| `POST admin/translations/settings/batch` | Present |
| `POST admin/uploads` | Present |
| `POST admin/uploads/presigned-urls` | Present |
| `POST admin/users/:id` | Present |
| `POST admin/users/:id/reset-password` | Present |
| `POST admin/users/:id/roles` | Present |
| `POST admin/users/me` | Present |
| `POST admin/views/:id/configurations` | Present |
| `POST admin/views/:id/configurations/:id` | Present |
| `POST admin/views/:id/configurations/active` | Present |
| `POST admin/workflows-executions/:id/cancel` | Present |
| `POST admin/workflows-executions/:id/compensation/retry` | Present |
| `POST admin/workflows-executions/:id/run` | Present |
| `POST admin/workflows-executions/:id/steps/failure` | Present |
| `POST admin/workflows-executions/:id/steps/success` | Present |

The [return workflow tests](../storefront/admin/admin_returns.blood) cover draft withdrawal, shipping actions, receiving and dismissal, undo, stock restoration and replay. See [receiving limits](API.md#receiving-a-return) for differences in inventory and refund behavior.

The [draft integration tests](../storefront/admin/admin_drafts.blood) cover tenant-specific variant pricing, pending edits, confirmation, cancellation, conversion failure and replay. The [database assertions](../storefront/sql/evidence.sql) check the converted order against the approved item snapshot, price overrides, promotion, shipping, tax, customer and stock.
