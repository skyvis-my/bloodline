# Medusa parity universe

Derived from the pinned Medusa commit `099ee0fc6e36300f7b5d654fbfd157ab573014e9` (the 2.25.6
release that [`upstream/sources.json`](../upstream/sources.json) pins) by reading the source tree
directly, not a summary:

```sh
gh api "repos/medusajs/medusa/git/trees/099ee0fc6e36300f7b5d654fbfd157ab573014e9?recursive=1"
```

## Verified API surface

| Measured | Result |
| --- | ---: |
| `packages/medusa/src/api/{admin,store}/**/route.ts` files | 319 |
| Exported HTTP handlers (`export const GET/POST/DELETE/PUT/PATCH = async (`) | 464 = 228 POST + 164 GET + 72 DELETE |
| Distinct `METHOD /normalized/path` pairs | 464 (409 admin, 55 store) |
| Pairs missing from Bloodline registrations | **0** |
| Bloodline pairs registered | 511 (450 admin, 61 store) |

Normalization matches [`checks/medusa.blood`](../checks/medusa.blood): a bracketed path segment
collapses to `:id`. `upstream/routes.txt` reproduces the 464 pairs exactly. The 47 pairs beyond
Medusa's set are Bloodline-only surfaces such as claim and exchange transitions that Medusa exposes
through workflows rather than HTTP.

Route registration parity is therefore a completed, reproduced measurement. It says nothing about
behavior: a registered path can still accept different input or return different units.

## Behavioral target

Behavior is measured against the upstream HTTP integration specs at the same commit, counted with
the same literal-declaration rule as [`upstream/check.mjs`](../upstream/check.mjs)
(`^ +(it|test)(("|'\`|\.each\()`)):

| Scope | Spec files | Declarations |
| --- | ---: | ---: |
| Admin | 96 | 1,181 |
| Store | 29 | 383 |
| **Total** | **125** | **1,564** |

Full upstream coverage means all 1,564 declarations have an equivalent Bloodline check that passes
in the native profile, and every lane ledger agrees with it. [`upstream/universe.tsv`](../upstream/universe.tsv)
assigns each spec file to exactly one lane so the total partitions without gaps or double counting:

| Lane | Spec files | Declarations |
| --- | ---: | ---: |
| p01_rbac | 22 | 216 |
| p02_auth | 5 | 66 |
| p03_cart | 6 | 151 |
| p04_order | 8 | 106 |
| p05_product | 3 | 189 |
| p06_search | 3 | 52 |
| p07_promotion | 3 | 92 |
| p08_payment | 9 | 66 |
| p09_loyalty | 6 | 60 |
| p10_translation | 3 | 61 |
| p11_aftersales | 1 | 3 |
| p12_draft | 3 | 49 |
| p13_inventory | 5 | 80 |
| p14_shipping | 8 | 51 |
| p15_customer | 5 | 63 |
| p16_pricing | 5 | 48 |
| p17_workspace | 5 | 24 |
| p18_identity | 7 | 86 |
| p19_workflow | 8 | 33 |
| p20_catalog | 10 | 68 |

`p01_rbac` owns every `*rbac*.spec.ts` file across features, because those declarations test the
role and policy engine rather than their surrounding resource. `p11_aftersales` and `p06_search`
look small here because Medusa ships no HTTP specs for claims, exchanges or the search module;
their remaining work is measured against the module families in
[`COVERAGE.md`](COVERAGE.md), not against this table.

## Reproducing the cache

The specs, the derived pair lists and the partition live outside the repository in
`~/.cache/bloodline/medusa-099ee0f/`. Refresh them by listing the pinned tree, downloading each
`*.spec.ts` and `route.ts` with `curl -g` (bracketed path segments need globbing off), and applying
the rules above.
