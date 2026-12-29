# Admin and Medusa Store API

## Fulfillment providers

Run the four original provider cases on each server and then the [paired workload](../upstream/locations/providers.mjs) from the repository root.

```sh
mkdir -p bench/local
out=$(mktemp -d "$PWD/bench/local/providers.XXXXXXXX")
MARKET_RAW_OUT="$out/providers.json" sh examples/commerce/run.sh providers
```

On PostgreSQL 19.0, Blood 0.0.25 and Node 25.9.0, three warmups preceded 30 alternating pairs with zero errors. Each sample used a fresh location. Creation and cleanup were outside the timer. The total sums the four request times within each sample before computing percentiles.

| Operation in ms | Market median | Market p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Attach | 1.724 | 2.234 | 29.573 | 33.307 |
| Filter by location | 0.892 | 1.152 | 27.291 | 32.462 |
| Detach | 1.667 | 2.229 | 30.565 | 46.033 |
| Confirm empty list | 0.869 | 0.988 | 27.104 | 31.557 |
| Total | 5.174 | 6.631 | 115.160 | 134.528 |

A second run of 30 pairs also completed without errors. The four-request median and p95 were 6.125 and 12.034 ms for Market and 129.617 and 273.094 ms for Medusa. The higher tail latency on both servers varied between runs. These local results apply only to this workload.

## Admin stock locations

Run `sh examples/commerce/run.sh locations` on PostgreSQL 19.0. The [client](../upstream/locations/locations.mjs) creates a named site, changes its name and retrieves the same ID. It checks both the updated response and the persisted name. The [samples](results/catalog/results-locations.json) include 30 alternating pairs after three warmups. Each total sums three sequential HTTP request times. Integration checks shared the host. Array writes and nested addresses are tested separately.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Create location | 1.232 | 1.515 | 25.336 | 28.300 |
| Rename location | 1.074 | 1.472 | 27.556 | 31.313 |
| Retrieve location | 0.549 | 0.773 | 23.629 | 26.190 |
| Location journey | 2.848 | 3.562 | 76.995 | 83.919 |

## Admin region reads

Run `sh examples/commerce/run.sh region-reads` on PostgreSQL 19.0. The [client](../upstream/regions/region-reads.mjs) creates two regions on each server before timing list, case-insensitive search sorted by descending currency code, and retrieval by ID. The [samples](results/catalog/results-region-reads.json) include 30 alternating pairs after three warmups. The total sums the request times. Other qualification jobs shared the host. These small-catalog reads exclude country assignment, price updates and checkout.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| List two regions | 1.126 | 2.112 | 27.966 | 35.717 |
| Search and order | 0.885 | 2.886 | 27.479 | 37.510 |
| Retrieve by ID | 0.840 | 2.391 | 27.458 | 37.310 |
| Three requests | 2.903 | 7.389 | 84.983 | 110.993 |

## Admin currency catalog

Run `sh examples/commerce/run.sh currencies` on PostgreSQL 19.0. The [client](../upstream/currency/currencies.mjs) requests the full code-ordered catalog, searches for Haitian Gourde, then retrieves it by code. The [samples](results/catalog/results-currencies.json) include 30 alternating pairs after three warmups. The total sums the three request times. The currency module and HTTP checks finished before timing began. This measures local reference reads and excludes exchange rates and checkout pricing.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| List 128 currencies | 1.361 | 1.949 | 25.448 | 30.934 |
| Search by name | 0.745 | 1.331 | 24.573 | 33.688 |
| Retrieve by code | 0.611 | 1.452 | 24.428 | 27.148 |
| All three requests | 2.710 | 4.647 | 75.307 | 93.097 |

## Payment provider switching

Run `sh examples/commerce/run.sh session-switch` on PostgreSQL 19.0. The [client](../upstream/payments/session-switch.mjs) opens a USD 150 system session before timing a switch to the pending provider and a switch back. Both requests must return one pending session for the selected provider, a new ID and the original amount. The [samples](results/payments/results-session-switch.json) cover 30 alternating pairs after three warmups. Other tests shared the host. No external payment service was timed.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Select pending provider | 1.589 | 1.993 | 11.515 | 16.135 |
| Return to system provider | 1.427 | 1.941 | 11.656 | 15.292 |
| Both requests | 3.109 | 3.896 | 23.207 | 31.069 |

## Pending provider checkout

Run `sh examples/commerce/run.sh pending-checkout` on PostgreSQL 19.0. The [client](../upstream/payments/pending-checkout.mjs) prepares a fresh cart, collection and pending session outside the timer. It times completion, reading the Admin order and polling the provider before payment arrives. Each pair must return an awaiting order, one matching collection with no payment, a pending session and a negative authorization result. The [samples](results/payments/results-pending-checkout.json) exclude three warmups and alternate execution order across 30 pairs. Medusa uses seeded shipping and Admin uses a local quote. These local API timings exclude provider delivery, capture and settlement. Other qualification jobs shared the host.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Complete cart | 6.638 | 12.708 | 81.308 | 184.458 |
| Read Admin order | 1.001 | 3.691 | 36.200 | 88.480 |
| Poll authorization | 2.621 | 6.240 | 46.510 | 77.909 |
| Total | 10.221 | 20.598 | 162.016 | 350.847 |

## Payment sessions and checkout

Run `sh examples/commerce/run.sh payment-sessions` and `sh examples/commerce/run.sh compare` on PostgreSQL 19.0. The [session client](../upstream/payments/payment-sessions.mjs) prepares a fresh USD 150 cart and collection before each timed sequence. It opens a pending session, writes browser and payment details, then patches the client data. It checks the session ID, amount, status, retained fields and explicit nulls. Both runs discard three warmups and alternate server order for 30 measured pairs.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Create session | 1.770 | 3.725 | 14.380 | 19.817 |
| Write client data | 1.323 | 4.061 | 8.189 | 12.054 |
| Patch client data | 1.256 | 3.499 | 7.890 | 17.963 |
| Three session requests | 4.402 | 9.769 | 29.748 | 47.909 |
| Guest checkout through retrieval | 27.030 | 208.325 | 410.064 | 790.575 |

[Session samples](results/payments/results-payment-sessions.json) compare Admin’s regional manual provider with Medusa’s original pending-authorization test provider. The latter echoes the client data while Medusa’s system provider discards it. No gateway or real authorization is timed. [Guest checkout](results/payments/results-payment-checkout.json) runs separately with the normal server configuration and verifies 33 orders per side.

## Storefront addresses and checkout

Run `sh examples/commerce/run.sh store-addresses` and `sh examples/commerce/run.sh compare` with PostgreSQL 19.0. The [address client](../upstream/store/store-addresses.mjs) prepares one authenticated customer per server before measuring HTTP durations. It creates a shipping address, changes the city and postal code, filters by city and country, and deletes the address. Assertions check the customer, address ID, unchanged street, shipping default and empty address book after deletion. The checkout run uses separate guests. Both workloads alternate server order, discard three warmups and measure 30 pairs.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Create shipping address | 1.509 | 2.053 | 8.902 | 11.117 |
| Patch address | 1.305 | 1.761 | 8.500 | 9.888 |
| Filter address book | 0.958 | 1.203 | 4.107 | 5.165 |
| Remove address | 1.248 | 1.509 | 7.354 | 9.233 |
| Four address requests | 5.078 | 6.336 | 29.556 | 33.884 |
| Guest checkout through retrieval | 24.042 | 39.833 | 340.658 | 456.955 |

[Address samples](results/customers/results-address.json) include one saved address at a time. Login is outside the timers. [Checkout samples](results/customers/results-address-checkout.json) include all 33 verified orders per store. These local results do not measure large address books or isolate the cost of Critical or Borm.

## Customer profiles and membership

The [profile client](../upstream/customers/customer-profile.mjs) creates a new guest for every pair, patches the guest's name and metadata, adds a default billing address, then searches by email with addresses expanded. It checks the ID, merged metadata, search count and default flag. Each server starts with an empty customer fixture and retains all 33 created guests. The [membership client](../upstream/customers/group-membership.mjs) now creates its guest through the same Admin route on both servers.

Run `sh examples/commerce/run.sh customer-profile`, `sh examples/commerce/run.sh group-membership` and `sh examples/commerce/run.sh compare`. Each PostgreSQL 19.0 run alternated server order for 30 measured pairs after three warmups. Each total uses the elapsed HTTP times from one sample. The guest checkout run verified 33 persisted orders per server.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Create guest | 1.670 | 2.455 | 30.398 | 40.746 |
| Patch profile | 1.417 | 3.049 | 32.519 | 40.970 |
| Add default address | 1.362 | 2.937 | 32.525 | 42.564 |
| Search with addresses | 0.952 | 1.670 | 28.597 | 38.953 |
| Four profile requests | 5.519 | 9.248 | 126.580 | 158.299 |
| Four membership requests | 4.343 | 5.442 | 106.667 | 115.357 |
| Guest checkout through retrieval | 24.711 | 41.774 | 345.592 | 863.146 |

Raw results cover [profiles](results/customers/results-profile.json), [memberships](results/customers/results-profile-groups.json) and [checkout](results/customers/results-profile-checkout.json). These local workloads use separate databases. They do not measure concurrent traffic or isolate framework overhead.

## Earlier customer-group update and checkout rerun

Run `sh examples/commerce/run.sh group-membership` and `sh examples/commerce/run.sh compare` on PostgreSQL 19.0. The [membership client](../upstream/customers/group-membership.mjs) uses one group and one registered customer per server. After three warmups, 30 measured pairs alternate server order. The client checks the returned ID and count after adding the customer and verifies the group is empty after removal. Timings include response decoding. The four-request total is calculated separately for each sample.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Add customer | 1.383 | 1.592 | 22.665 | 25.338 |
| List members | 0.656 | 0.754 | 21.106 | 23.498 |
| Remove customer | 1.098 | 1.303 | 22.629 | 24.631 |
| List empty group | 0.593 | 0.890 | 21.056 | 23.247 |
| Four Admin requests | 3.774 | 4.298 | 87.677 | 95.175 |
| Guest checkout through retrieval | 21.576 | 48.817 | 288.908 | 567.146 |

[Membership samples](results/customers/results-membership.json) describe a small local group. [Guest checkout](results/customers/results-membership-checkout.json) ran separately and verified 33 persisted orders on each server. It does not exercise VIP pricing. The [HTTP regression](../upstream/pricing/tier-fixture.mjs) verifies that removing membership invalidates the discounted quote.

## Earlier paired checkout and connection pooling

On 29 December 2026, both stores completed 33 guest orders on one Apple M4 Pro with PostgreSQL 19.0. Three orders per store warmed the servers. The next 30 pairs alternated which store went first. One Node 22.23.4 client measured wall time through HTTP response decoding and order retrieval on loopback. The [results](results/baseline/results.json) report nearest-rank percentiles in milliseconds.

| Operation | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Browse through order retrieval | 20.379 | 27.638 | 278.478 | 330.886 |
| Completion request | 3.726 | 4.444 | 62.295 | 71.203 |
| Order retrieval | 0.474 | 0.711 | 8.466 | 10.599 |

The [earlier PostgreSQL 19 run](results/baseline/results-pg19-before-borm.json) recorded 38.159 ms median and 42.885 ms p95 for Admin. The new run uses a shared two-connection pool, Borm query builders and a single statement for validating and claiming a new receipt.

### Connection reuse

A [second run](results/baseline/results-pg19-discard.json) used the same code, fixtures and PostgreSQL 19.0 binaries. The only code change in a temporary copy replaced `pool.release(move lease)` with `pool.discard(move lease)` in [dispatch](../admin/server.blood). The control therefore opened a fresh connection on every request. Both runs passed the same database checks.

| Admin connection policy | Median | p95 |
|---|---:|---:|
| Reuse | 20.379 ms | 27.638 ms |
| Discard | 81.922 ms | 168.232 ms |

Admin’s median was 75.1% lower in the pooled run. Medusa’s median also shifted from 278.478 to 353.509 ms without any Medusa code change, so timing variation contributes to the observed difference. This comparison holds the Borm version guard and Critical receipt logic constant. It does not measure their individual overhead.

The [previous paired run](results/pricing/results-before-group-prices.json) measured 21.629 ms for Admin and 318.501 ms for Medusa at the median. The guest checkout here uses unlinked products. The [inventory tests](../upstream/locations/inventory.mjs) exercise component allocation and competing buyers separately. Neither run isolates the cost of the group pricing changes.

### Reproduction

The [PostgreSQL 18.7 run](results/baseline/results-pg18.7.json) used the same workload. Admin recorded 37.301 ms median and 48.263 ms p95 end to end. Medusa recorded 248.378 ms median and 308.516 ms p95. A single run per version cannot isolate the effect of the database upgrade.

Run `sh examples/commerce/run.sh compare` from the repository root. It starts the [Admin comparison app](../storefront/benchmark.blood) and a [Medusa 2.25.6 Store API](../../../extensions/borm/commerce/medusa) with separate databases. The [HTTP client](../../../extensions/borm/commerce/medusa.mjs) uses a fresh cart, one $12 tea, US guest address, free shipping and zero tax. Both application servers execute their own code and persist real orders. No actual funds move.

Both clients make ten calls per order. They browse products, create a cart, add one line, submit guest details, fetch shipping options, select delivery, create a payment collection, open a session, complete the cart and retrieve the order. Each Admin POST supplies a unique idempotency key. The benchmark measures fresh submissions. Replay and conflict behavior are exercised separately by the integration client. Admin uses the Alice test identity for guest details. Checkout records pending offline payment, deducts inventory and returns a receipt decision. The SQL checks verify 33 orders, 33 pending sessions, 231 Critical command receipts (including 33 checkout receipts), 231 journal entries, 33 audit entries, 33 outbox rows and 33 units sold.

Medusa uses a publishable key. The full built-in completion workflow authorizes the system payment provider, reserves inventory and returns an order. A final retrieval confirms persistence. SQL checks verify 33 orders, authorized payment sessions and reserved units. The local server has its admin UI disabled and uses in-memory locking and local events.

The difference includes the API shape, payment semantics, response sizes and amount of work. This single-client measurement cannot establish a general runtime speed ratio, throughput under contention or production latency.

The [previous native run](results/baseline/results-native.json) measured 35.288 ms for Admin and 310.158 ms for Medusa at the median. The [first integration run](results/baseline/results-first.json) measured 39.834 ms and 381.024 ms. Both servers varied between runs. These historical measurements cannot isolate Critical overhead. The current run compares the [Critical core and PostgreSQL adapter](../../../extensions/critical/runtime/) with the Medusa Store API. It excludes Critical's Borm coordinator, admission lanes, delivery worker and fleet limits. With 30 observations the p95 is the second slowest journey. See [coverage](COVERAGE.md) for gaps outside checkout.

### Admin collection lifecycle

Run `sh examples/commerce/run.sh collections` with the same PostgreSQL 19.0 and Node 22 environment. The [client](../upstream/catalog/collections.mjs) uses a new database for each server, the storefront's demo admin identity and a disposable Medusa Admin API key. Three warmup pairs precede 30 measured pairs with alternating server order. The [raw samples](results/catalog/results-collections.json) include individual request timings in milliseconds. Each total sums six HTTP requests through response decoding. Assertions, fixture setup and the post-delete empty-object check are outside the timers.

| Operation | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Create | 2.423 | 5.628 | 40.448 | 65.506 |
| Attach two products | 3.521 | 10.892 | 51.616 | 72.451 |
| Rename with products | 2.882 | 15.197 | 47.699 | 70.596 |
| Read with products | 1.677 | 6.572 | 38.217 | 65.044 |
| Detach both products | 3.280 | 12.544 | 51.940 | 95.536 |
| Delete | 1.842 | 3.240 | 37.684 | 71.818 |
| Six requests | 16.518 | 65.239 | 285.654 | 374.489 |

The client verifies the original collection ID, external ID, linked product titles and collection references after renaming. It also checks the empty membership, deletion response and subsequent absence. The fixture catalog, authentication and returned product fields differ between servers. This local comparison measures the two implementations as configured and cannot isolate framework overhead.

### Automatic gift repricing

Run `sh examples/commerce/run.sh buyget` to create a qualifying item and a gift priced at USD 100 each, then register an automatic 100% discount for one gift. The [client](../upstream/pricing/buyget.mjs) checks that the two-item cart costs USD 100 and that removing the qualifier leaves the gift alone at USD 100. It verifies both the deletion response and the subsequent cart read. Setup and assertions are outside the timers. The [samples](results/pricing/results-buyget.json) contain 30 measured pairs in milliseconds after three warmups, alternating which server runs first. Admin uses its tenant shopper identity and Medusa uses a publishable key.

| Operation | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Create discounted cart | 2.051 | 2.634 | 53.364 | 77.160 |
| Remove qualifier | 1.686 | 1.990 | 34.981 | 82.441 |
| Retrieve cart | 1.227 | 1.653 | 8.227 | 11.462 |
| Three requests | 4.998 | 6.066 | 97.110 | 140.779 |

### Store variant discovery

Run `sh examples/commerce/run.sh variant-reads` with the same PostgreSQL 19.0 setup. The [client](../upstream/catalog/variant-reads.mjs) creates an isolated channel, a warehouse with ten units, a publishable key and a USD 25 variant per server. It alternates request order for 30 measured pairs after three warmups. Every pair checks the variant ID, quantity, currency and exact price. The total sums the two HTTP durations in each sample. Setup and assertions run outside the timers.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Filtered listing with inventory | 2.256 | 5.557 | 12.157 | 30.354 |
| Variant with calculated price | 2.109 | 4.887 | 9.921 | 23.575 |
| Two requests | 4.431 | 10.443 | 21.466 | 50.411 |

[Raw samples](results/catalog/results-variant-reads.json) cover a single SKU on a local database. Admin uses a tenant bearer identity and public key ID. Medusa uses a publishable token. The checkout comparison above uses different routes and excludes variant discovery.

### Quantity pricing

Run `sh examples/commerce/run.sh tier-reads` with both stores on PostgreSQL 19. The [paired client](../upstream/pricing/tier-reads.mjs) creates a cart and adds one unit before starting the timers. Three alternating warmups precede 30 measured pairs. Each timed operation checks the resulting line identity, quantity, unit price, comparison price and total after the response arrives.

| Operation in ms | Admin median | Admin p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Merge two more units | 7.013 | 16.010 | 144.693 | 483.528 |
| Increase to five units | 8.650 | 14.676 | 132.756 | 325.895 |
| Return to two units | 9.112 | 26.426 | 107.487 | 351.205 |
| Three requests | 28.175 | 52.598 | 431.077 | 1076.773 |

[Raw samples](results/pricing/results-tier-prices.json) measure the combined cost of HTTP, cart writes and repricing. The benchmark uses one SKU and two USD sale ranges.
