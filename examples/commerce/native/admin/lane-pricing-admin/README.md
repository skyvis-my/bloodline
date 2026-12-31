# Lane `lane-pricing-admin` — Admin price lists, price preferences, batch rules

Medusa pin `099ee0fc6e36300f7b5d654fbfd157ab573014e9` (v2.25.6), universe lane `p16_pricing`,
scope `admin`: 5 specs, 48 declarations (`upstream/universe.tsv:92-96`).

Nothing is installed or run from this directory on purpose. `native/install.sh:5` installs every
`native/admin/*/*.sql` into every database, and `run.sh:144` stages every `native/admin/*/*.blood`
as a trial suite. A slice that cannot be executed against Postgres — which is this one — must not put
DDL or a study here, because an unverified file would enter every install and every suite run, and
`ON_ERROR_STOP=1` stops the whole install at the first ERROR for all 30 lanes.

`install.sh:8` skips `native/admin/p[0-9][0-9]_*`, so `native/admin/p16_pricing/` is a parallel,
never-loaded mirror: its `p16_sql_writes.sql:20` only *documents* `shop.api_pricebatch_update`, whose
real definition is `native/admin/pricing/lists.sql:605` — `pricing` is not skipped and is installed.
The base tables are not in `admin/migrations` on this path either: the native DB takes
`public.price_list` and `public.price_list_rule` from `prototype/medusa/schema.sql:1158` and `:1174`
(`run.sh:200`), where `status` is CHECKed to `active|draft` and `type` to `sale|override` and there is
no `starts_at < ends_at` CHECK. Ledger line numbers are not reliable:
`guides/parity/p16_pricing/04-declaration-ledger.md:18` cites `lists.sql:657` for that function.

## Where the lane's work lives

| Concern | Path |
| --- | --- |
| Pinned Admin price-list write bodies, both hosts | `upstream/parity/pricing-admin-sale-list/` |
| Same bodies, Market only | `upstream/native/pricing-lane-admin/` |
| Existing price-list coverage | `upstream/parity/price-list/` (candidate), `upstream/native/pricing/price-list-{create-read,update-delete,rules,batch-rules}` |
| Price preferences, covered and confirmed | `upstream/parity/price-preference/`, `upstream/native/pricing/price-preference-crud` |
| Route table | `admin/operations.blood:259-266`, `:896`, `:1100-1104` |
| Handlers the parity run reaches | `native/admin/pricing/lists.sql` (`shop.api_pricebatch_*`), dispatched by `native/sql/91_admin.sql:338-339` |
| Blood route handlers for the prototype server | `admin/pricing/pricelists.blood`, `admin/pricing/pricebatch.blood` |
| Money arithmetic and its bounds | `admin/pricing/money.blood`, `admin/pricing/pricing.blood` |
| Minor-unit base price resolution | `native/sql/18_variant_price.sql` |
| Promotion budget redemption under the pricing lock | `native/sql/29_pricing.sql` |

## Declaration ledger

- `price-preference/admin/price-preference.spec.ts` 8/8 — confirmed lane.
- `currency/admin/currency.spec.ts` 3/3, `tax-region/admin/tax-region.spec.ts` 4/5, `sales-channel/
  admin/sales-channel.spec.ts` 14/15, `price-list/admin/price-list.spec.ts` 17/17 source-pinned.
- `tax-region/admin/tax-region.spec.ts:169` is unportable: it resolves `Modules.TAX` and spies on
  `listTaxRegions`, so no HTTP run can express it.
- `sales-channel/admin/sales-channel.spec.ts:252` is a behaviour reversal, not a message: Medusa
  refuses to delete a channel a store names as default, `native/admin/catalog/channels.sql:215`
  clears the reference. Another lane's file; see the handoff.
- `price-list/admin/rbac.spec.ts` (4) belongs to `p01_rbac`, not here.

Nothing in `native/sql/18_variant_price.sql`, `native/sql/29_pricing.sql` or `admin/pricing/` was
changed by this slice: the four pinned failures all land in `native/admin/pricing/lists.sql`, and the
precedence the bodies depend on (a price-list tier beating the default price, the region's own
currency over the store default, `amount` filed as sent) is already what those files implement. The
currency-change pricing snapshot from the previous commit is untouched.
