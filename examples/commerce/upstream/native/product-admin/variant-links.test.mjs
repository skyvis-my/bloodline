// Native Admin variant inventory-item link add/update/delete and the variant list/search shapes,
// market server only. The pinned bodies and the per-case fixture runner live with the paired suite
// so both servers read one copy.
import assert from "node:assert/strict"
import "../../parity/product-admin-variant-links/run.test.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
