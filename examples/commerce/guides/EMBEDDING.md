# Build an application with Admin

Keep the shared [Critical package](../../../extensions/critical/runtime/) and `admin`, retain the Borm dependencies in the package manifests and [lockfile](../package.lock), and replace the `storefront` member with your own package in the workspace template and runner. Use the existing [manifest](../storefront/package.blood) and [workspace grants](../workspace.blood.in) as a starting point. Apply all [SQL migrations](../admin/migrations/) in the order matched by `admin/migrations/*/*.sql`, excluding the Medusa-only `99_parity_lanes.sql`, once in a fresh database under the schema owner. Use a separate runtime role with the grants in [runtime_grants.sql](../storefront/sql/runtime_grants.sql). Set `MARKET_URL` to its PostgreSQL URL.

1. Construct [admin.Store](../admin/configuration/config.blood). The identity hook accepts the single Authorization value and returns an optional tenant, subject and admin role. Missing or invalid claims fail closed.
2. Supply a discount callback in integer minor units. Return `.None` to reject a coupon and `.Some(0)` for no discount. Configure a country, currency, shipping rate and tax basis points. A zero free-shipping threshold disables the waiver.
3. Supply a payment decision function. The callback reads the scoped cart ID, version, total and currency. Pending and authorized decisions permit the order. Declined rolls back inventory and receipt reservation. These hooks are pure. A real payment integration needs a separate settlement and reconciliation workflow.
4. Implement `admin.Factory.settings` to return a consistent store on each worker. Use `admin.serve` for two loopback workers or provide the `admin.Api(pool, store, admin.site())` HTTP layer with a host-owned `borm_db.Pool` in a host you own. [storefront/main.blood](../storefront/main.blood) shows the default setup. [storefront/benchmark.blood](../storefront/benchmark.blood) shows a second configuration without framework edits.

```sh
cd examples/commerce
sh run.sh blood test admin critical storefront
sh run.sh blood check
sh run.sh blood lint
sh run.sh blood build storefront.main --release -o /tmp/commerce-storefront
```
