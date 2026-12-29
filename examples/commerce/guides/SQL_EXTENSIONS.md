# Extending Critical and Borm for Admin

At the time of the [SQL audit](SQL_AUDIT.md), all 235 sites in this phase used `bf_pg_tx.Plan`. The [locked Borm package](../package.lock) provides `features/run-transactions/postgres/writes/composition.blood`. Admin supplies trusted expression fragments and separate positional parameters. Borm renders the operation, ordered clauses, stage names, recursive and materialized CTEs and a single bind space. PostgreSQL executes the result on the original lease.

[Critical's tenant plan](../../../extensions/critical/runtime/commands/plans.blood) validates and binds the tenant in slot one for 230 sites. Upload grant consumption (268) now binds the digest input second. The five direct Borm plans cover role input validation (24), a deleted-address response (67), view metadata (158), upload owner discovery (267) and region input validation (462).

The builder checks slot coverage and requires a filter on each update and delete. It cannot establish the meaning of a predicate. Admin must still scope each independent branch, qualify joins and preserve lock targets. Operation targets, function arguments, subqueries and JSON expressions can contain SQL. They must come from application code or closed mappings. Never interpolate request data into a fragment. Function arguments use SQL expressions with positional references, so PostgreSQL still validates their types.

## Coverage and parity requirements

| Operation family | Sites | SQL constructs to preserve | What must remain true |
|---|---:|---|---|
| Function calls with bound arguments | 31 | Borm renders a checked schema, function, ordered parameters, fixed casts and optional result cast. Critical supplies the tenant for scoped signatures. | Preserve overload resolution, SQL NULL, result shape and caller transaction. |
| Function calls with expressions | 9 | Constants, NULLIF, COALESCE, CASE and JSON constructors in the argument list. | Missing, empty and explicit null input retain different meanings. |
| Document and relational reads | 72 | Correlated subqueries, ordered JSON aggregates, filtered totals and set-returning sources. | Keep empty arrays, stable ordering, outer joins, counts on empty pages and explicit lock targets. |
| Insert from a query | 32 | A SELECT source in the insert plan, including expanded JSON or CSV rows and conflict handling. | Preserve duplicate handling, source scope, row count and one snapshot. |
| Updates and deletes with related tables | 7 | UPDATE FROM and DELETE USING with qualified aliases and tenant equality. | A matching foreign tenant must never authorize a change. |
| Other updates and deletes | 29 | Bound arithmetic, JSON updates, guarded predicates, EXISTS and set membership to assignments and filters. | A concurrent stock change must be checked by the same write. Preserve zero-row outcomes. |
| Inserts with computed values or conflicts | 7 | Value expressions and partial-index conflict targets. | Enforce the same uniqueness predicate, including retired or withdrawn rows. |
| Common table expressions | 48 | Plans mix read and write stages, materialization, returned relations and a final projection. | Preserve lock order, single evaluation, snapshot visibility and the exact returned rows. |

These are mutually exclusive groups by outer statement shape. A site may require several features. The classification uses the PostgreSQL parse tree for 229 sites and source inspection for six templates with interpolated SQL fragments (215, 219, 269, 284, 285 and 309). For example, 386 calls a function over joined rows, so it belongs to reads. The first two groups together cover 40 of 235 sites (17.0%).

## Regression checks

Compare rendered statements with their previous SQL, accounting for whitespace and the parameter swap in 268. Exercise dynamic projections with actual requests. In particular, verify empty and duplicate membership (14–16), one-time invitation tokens (4), event administration (42–47), guarded stock arithmetic (242–243) and partial unique conflicts (385 and 498). A function invoked by SELECT can mutate data, so keep its route's write classification.

Run `sh examples/commerce/run.sh blood test admin critical storefront` and `sh examples/commerce/run.sh verify`. The live suite exercises the original transaction and worker paths. It does not independently exercise every possible fragment or input.

## Audit IDs by statement shape

IDs refer to the original sites in the [statement inventory](SQL_AUDIT.md).

- **CTE** (48) — 4, 5, 9, 11, 18, 33, 103, 104, 108, 122, 126, 127, 148, 149, 193, 201, 214, 225, 226, 238, 239, 240, 247, 258, 266, 268, 284, 285, 297, 309, 324, 333, 346, 421, 426, 427, 450, 453, 495, 497, 512, 513, 514, 515, 522, 544, 545, 546
- **Read** (72) — 7, 14, 24, 25, 26, 28, 31, 59, 60, 67, 76, 82, 84, 85, 91, 94, 100, 105, 109, 111, 116, 117, 118, 133, 135, 157, 158, 170, 183, 191, 200, 204, 208, 215, 219, 267, 269, 273, 275, 289, 320, 329, 341, 360, 361, 364, 365, 367, 369, 371, 376, 377, 378, 383, 384, 386, 389, 395, 401, 404, 405, 407, 433, 434, 441, 442, 443, 446, 462, 489, 539, 540
- **Insert from query** (32) — 15, 27, 86, 98, 112, 113, 119, 174, 179, 182, 185, 205, 209, 220, 286, 296, 312, 315, 338, 362, 363, 366, 370, 379, 382, 409, 417, 432, 435, 447, 463, 500
- **Delete** (11) — 16, 29, 87, 206, 210, 222, 288, 368, 436, 448, 524
- **Call** (31) — 42, 43, 44, 45, 46, 47, 75, 95, 97, 106, 143, 150, 159, 160, 162, 163, 166, 178, 184, 199, 274, 276, 277, 278, 337, 397, 400, 406, 413, 437, 536
- **Expression call** (9) — 69, 79, 120, 161, 164, 317, 318, 331, 494
- **Update** (18) — 70, 72, 74, 110, 155, 195, 198, 228, 242, 243, 251, 257, 327, 358, 496, 523, 535, 556
- **Values** (7) — 99, 130, 298, 326, 385, 465, 498
- **Joined update** (6) — 107, 114, 221, 287, 392, 464
- **Joined delete** (1) — 229
