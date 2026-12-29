# Critical and Medusa at checkout

| Feature | This Critical example | Medusa v2 |
|---|---|---|
| Cart and catalog | Two products, one price each, add, resize or remove lines | [Cart module](https://docs.medusajs.com/resources/commerce-modules/cart) and [Product module](https://docs.medusajs.com/resources/commerce-modules/product) provide reusable domain models |
| Completion | One guarded command and a separate receipt lookup | [Complete cart workflow](https://docs.medusajs.com/resources/references/medusa-workflows/completeCartWorkflow) coordinates order creation, inventory and payment validation |
| Stock | Deduct on commit in one PostgreSQL database | [Inventory module](https://docs.medusajs.com/resources/commerce-modules/inventory) supports reservations and stock locations |
| Failure handling | Version check, durable keyed receipt and local transaction rollback | [Workflow steps](https://docs.medusajs.com/learn/fundamentals/workflows) can define compensation for effects across services |
| Payment and fulfillment | No external effects, one pending outbox row per order | Medusa provides [payment](https://docs.medusajs.com/resources/commerce-modules/payment) and [fulfillment](https://docs.medusajs.com/resources/commerce-modules/fulfillment) modules |

Use Critical when the important guarantee is a single database commit and you own the commerce rules. Medusa provides more of the commerce domain when you need provider integrations or multi-step orchestration.

## Full Store API experiment

Run `sh extensions/borm/commerce/run.sh compare` from the repository root. The [runner](compare.sh) installs the locked Medusa dependencies into a temporary directory, runs Medusa migrations and the [seed](medusa/src/scripts/seed.js), then starts the production HTTP server with its admin UI disabled. No calls are routed between the two stores. They use separate databases in the same PostgreSQL cluster.

The [external Node client](medusa.mjs) alternates which store goes first. Each store gets three warmups and 30 measured guest orders with one client, fresh carts, the same US guest address, one $12 tea, zero tax and free shipping. The timer includes HTTP transport and JSON decoding. Each run checks the persisted order ID, currency, price, quantity and email. Median and p95 use nearest rank. The separate Blood-only microbenchmark includes receipt replay and status recovery and is excluded here.

| Stage | Blood | Medusa |
|---|---|---|
| Catalog through shipping | List products, create cart, add line, submit guest details, list options, select method | Same six calls with a publishable key, region, variant and shipping option IDs |
| Payment | Select offline payment on the cart | Create a collection and initiate the default system payment session |
| Completion | Commit the order, deduct stock and return a decision | Execute Medusa’s built-in complete cart workflow, authorize the test session, reserve stock and return the order |
| Retrieval | Read the committed snapshot by cart ID | Read order details by order ID |

These are nine and ten HTTP requests respectively. The end-to-end result compares these two configured applications. Medusa performs additional domain work and returns larger objects. Blood stores prices in cents, Medusa in dollars. No payment network, real shipment, Redis, production authentication or concurrency load is involved. Medusa uses local events and in-memory locks. Blood opens a PostgreSQL connection per storefront data request and pools Critical writes. Both use the same loopback host.

## Measured 29 December 2026

[Per-request results](results.json) from one Apple M4 Pro run using PostgreSQL 18.7, Blood 0.0.25 release builds, Node 22.23.4 and Medusa 2.25.6. Other builds were active on the host. Times are milliseconds.

| Guest flow | Blood median | Blood p95 | Medusa median | Medusa p95 |
|---|---:|---:|---:|---:|
| Browse through order retrieval | 36.480 | 124.800 | 479.895 | 1,671.907 |
| Completion request alone | 1.423 | 12.241 | 90.159 | 301.062 |
| Order retrieval alone | 3.492 | 11.896 | 14.774 | 33.913 |

The median end-to-end time was about 13.2 times as long on the configured Medusa server. Completion alone is a narrower operation on Blood, which returns a receipt decision. Use the full flow for planning. These measurements do not establish production throughput or a general framework speed ratio. With 30 samples p95 is the second slowest observation.

Both servers completed 33 comparison orders including warmups. Medusa recorded 33 authorized sessions and reserved 33 units. The Blood database reconciled 52 orders against inventory, receipts, audit and outbox after 19 additional orders from the walkthrough, last-mug race and local benchmark. The losing cart returned 412 and had no order.
