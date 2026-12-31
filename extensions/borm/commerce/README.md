# Headless shop with Critical checkout

The storefront, checkout server, client, race test and local benchmark run in Blood. A synthetic guest can browse products, edit quantities, submit a US address, choose shipping, select offline payment and retrieve the resulting order. The [Medusa comparison](compare.md) covers feature scope and the paired benchmark.

## Run locally

Use a Git checkout containing Bloodline commit `a065a8d`, Blood 0.0.28 for the storefront, Blood 0.0.25 for the archived checkout server, a Borm checkout containing the server pin `a1c8d3c` at `$BORM_ROOT` (default `~/Projects/borm`), PostgreSQL server and client tools, curl and OpenSSL. Set `PG_BIN` to override `pg_config --bindir`. Comparison mode also uses Node 22 and npm to run Medusa and an independent HTTP load client. It needs port 18529 and about 1 GB for dependencies. Run as a non-root user with loopback ports 18526–18528 free.

```sh
sh extensions/borm/commerce/run.sh verify
sh extensions/borm/commerce/run.sh compare
sh extensions/borm/commerce/run.sh serve
```

The storefront uses the shared [Borm session adapter](../session/driver.blood) and [pinned packages](package.lock). Choose one command at a time. Each creates a disposable PostgreSQL cluster and builds a fresh Critical server from the pinned starter. Verify exercises the API, races two carts for the last mug, times seven checkout phases and checks database invariants. Compare starts the full Medusa 2.25.6 Store API on a separate database and measures both servers over HTTP. Serve keeps the API running until Ctrl-C. Stopping it deletes all data.

During serve, step through [checkout.http](checkout.http) in VS Code REST Client or run the [Blood client](app/client.blood) in a second terminal.

```sh
cd extensions/borm/commerce
blood run commerce.client.main -- http://127.0.0.1:18527
```

## HTTP contract

Send `Authorization: Bearer demo` on all storefront calls. This public fixture token maps to one shared shopper. Anyone on this machine can act as that shopper. Use synthetic data only.

| Method | Path | Result |
|---|---|---|
| GET | /store/products | Prices in integer minor units and available stock |
| POST | /store/carts | Empty body creates a cart at version 1 |
| GET | /store/carts/{id} | Current version, lines and completion flag |
| POST | /store/carts/{id}/line-items | `{"product_id":"tea","quantity":2}` adds two units and advances the version |
| POST | /store/carts/{id}/line-items/{product} | Set an absolute quantity with `{"quantity":1}` or remove the line with zero |
| POST | /store/carts/{id} | Set the guest email and US delivery address using the [sample payload](app/client.blood) |
| GET | /store/shipping-options | Available synthetic delivery option |
| POST | /store/carts/{id}/shipping-methods | Select free delivery with `{"option_id":"standard"}` |
| POST | /store/carts/{id}/payment-sessions | Select `{"provider_id":"offline"}` after delivery. Changes to lines or address clear this selection. |
| POST | /store/carts/{id}/complete | Empty body returns an applied or replayed decision |
| GET | /store/carts/{id}/complete/status | Confirms the original receipt |
| GET | /store/orders/{id} | Committed price snapshot and total, keyed by cart ID |

For completion and status, send the same unique `Idempotency-Key` and quoted **pre-checkout** version, e.g. `If-Match: "2"`. A reused key with different intent returns 409. A stale version, empty cart, incomplete checkout setup or insufficient stock returns 412. If the outcome is uncertain, check status with the original headers before retrying. Adding a line increments quantity on every call.

## What runs where

[store.blood](app/store.blood) handles HTTP on 18527. [cart.blood](app/cart.blood) uses a separate PostgreSQL role for catalog, cart edits and order reads. It cannot set the completion flag. [configure.blood](app/configure.blood) specializes the generated bodyless command pair for `cart.complete` and mounts only that pair on 18526. The demo raises the write budget from 20 to 200 attempts per minute for its single principal.

Critical owns the [transaction](../../critical/service/commands/atomic.in). The Borm versioned update locks the cart. A [PostgreSQL trigger](sql/shop.sql) locks product rows in ID order, checks every quantity, decrements stock and snapshots the order. Returning no updated row aborts the receipt reservation. A successful transaction commits the receipt, order, stock, audit and outbox together. [Evidence checks](sql/evidence.sql) reconcile those records after each test run.

The trigger is an example-specific extension outside the standard Critical profile. The runner applies SQL directly to a fresh database. The generic project contract files in the temporary starter describe the original starter and should not be published as storefront OpenAPI. The outbox is queued only. Delivery and payment are synthetic. Tax, refunds, multi-shopper authorization and production deployment are outside this example.
