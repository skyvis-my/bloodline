# P05 Product Lane — Checks Index

> **Lane**: p05 — Product CRUD, variants, import/export, SKU search
> **Last updated**: 2026-12-30

## Check Functions

The following check functions are defined in the p05_product lane and should be called from `study.blood`:

| File | Function | Purpose |
|---|---|---|
| `smoke.blood` | `p05_smoke()` | Basic authorization and policy smoke tests |
| `p05_sql_reads_wire.blood` | `p05_sql_reads_study()` | SQL read path verification (list, detail, variant, SKU search) |
| `p05_deny_checks.blood` | `p05_deny_checks()` | Negative matrix: anonymous, wrong tenant, wrong owner, invalid payload, oversized body, missing idempotency key |
| `p05_write_checks.blood` | `p05_write_checks()` | Write paths: product CRUD, variant lifecycle, batch ops, option batch, import/export, collection-product batch, replay, SKU search after write, status validation, inventory link validation, denial cases |

## Proposed study.blood Wiring

The serial integrator should update `study.blood` to call:

```blood
namespace storefront.verify

priv fn p05_study() needs { http.Client } fails { Failure } {
    p05_smoke()?
    p05_sql_reads_study()?
    p05_deny_checks()?
    p05_write_checks()?
}
```
